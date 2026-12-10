import SwiftData
import SwiftUI

/// Library of connections: sidebar on large screens, glass card grid in the detail area.
struct HomeView: View {
    enum Filter: Hashable {
        case all, favorites, recent
    }

    @Query(sort: \ConnectionProfile.createdAt) private var profiles: [ConnectionProfile]
    @Environment(\.modelContext) private var modelContext
    @Environment(\.openSession) private var openSession
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows

    @State private var filter: Filter? = .all
    @State private var browser = BonjourBrowser()
    @State private var editor: ConnectionEditorView.Mode?
    @State private var searchText = ""
    @State private var showsSettings = false
    @State private var pendingDeletion: ConnectionProfile?

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            grid
        }
        .sheet(item: $editor) { mode in
            ConnectionEditorView(mode: mode)
        }
        #if os(iOS)
        .sheet(isPresented: $showsSettings) {
            NavigationStack { SettingsView() }
        }
        #endif
        .confirmationDialog(
            "Delete \(pendingDeletion?.displayName ?? "")?",
            isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let profile = pendingDeletion { delete(profile) }
            }
        }
        .onAppear { browser.start() }
        .onDisappear { browser.stop() }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        List(selection: $filter) {
            Section("Library") {
                Label("All Connections", systemImage: "rectangle.stack")
                    .badge(profiles.count)
                    .tag(Filter.all)
                Label("Favorites", systemImage: "star")
                    .tag(Filter.favorites)
                Label("Recent", systemImage: "clock")
                    .tag(Filter.recent)
            }
            Section("Nearby") {
                if let error = browser.errorMessage, !browser.isBrowsing {
                    Label {
                        Text("Can't search the local network. Allow Local Network access in Settings. (\(error))")
                    } icon: {
                        Image(systemName: "exclamationmark.triangle")
                    }
                    .foregroundStyle(.secondary)
                    .font(.callout)
                } else if browser.services.isEmpty {
                    Label(browser.isBrowsing ? "Searching…" : "No servers found", systemImage: "antenna.radiowaves.left.and.right")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                }
                ForEach(browser.services) { service in
                    Button {
                        editor = .new(name: service.name, bonjourName: service.name, bonjourDomain: service.domain)
                    } label: {
                        Label(service.name, systemImage: "desktopcomputer")
                    }
                    .buttonStyle(.plain)
                    .help("Save this server")
                }
            }
            Section("Try It") {
                Button {
                    openSession(.demo)
                } label: {
                    Label("Demo Desktop", systemImage: "sparkles.rectangle.stack")
                }
                .buttonStyle(.plain)
            }
        }
        .navigationTitle("VNCChat")
        #if os(macOS)
        .navigationSplitViewColumnWidth(min: 200, ideal: 240)
        #endif
        .toolbar {
            ToolbarItem {
                Button { editor = .new() } label: {
                    Label("Add Connection", systemImage: "plus")
                }
                .keyboardShortcut("n", modifiers: [.command])
            }
        }
    }

    // MARK: Grid

    private var visibleProfiles: [ConnectionProfile] {
        var list = profiles
        switch filter ?? .all {
        case .all: break
        case .favorites: list = list.filter(\.isFavorite)
        case .recent:
            list = list.filter { $0.lastConnectedAt != nil }
                .sorted { ($0.lastConnectedAt ?? .distantPast) > ($1.lastConnectedAt ?? .distantPast) }
        }
        let query = searchText.trimmingCharacters(in: .whitespaces)
        if !query.isEmpty {
            list = list.filter {
                $0.displayName.localizedCaseInsensitiveContains(query) || $0.host.localizedCaseInsensitiveContains(query)
            }
        }
        return list
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 280, maximum: 420), spacing: 20)], spacing: 20) {
                if filter == .all || filter == nil, searchText.isEmpty {
                    ConnectionCard(
                        title: "Demo Desktop", subtitle: "Built-in sample screen, works offline",
                        thumbnail: nil, tint: .accentColor, badge: "Offline", symbol: "macwindow"
                    ) {
                        openSession(.demo)
                    }
                    .contextMenu { newWindowButton(.demo) }
                }
                ForEach(visibleProfiles) { profile in
                    ConnectionCard(
                        title: profile.displayName,
                        subtitle: profile.addressDescription,
                        thumbnail: profile.thumbnail,
                        tint: .profileColor(profile.colorIndex),
                        badge: profile.lastConnectedAt.map { $0.formatted(.relative(presentation: .named)) },
                        isFavorite: profile.isFavorite
                    ) {
                        openSession(.saved(profile.id))
                    }
                    .contextMenu { menu(for: profile) }
                }
                addCard
            }
            .padding(24)
        }
        .scrollContentBackground(.hidden)
        .background(AppBackground())
        .navigationTitle(title)
        .searchable(text: $searchText, prompt: "Search connections")
        .toolbar {
            #if os(iOS)
            ToolbarItem(placement: .topBarTrailing) {
                Button { showsSettings = true } label: {
                    Label("Settings", systemImage: "gearshape")
                }
            }
            #endif
        }
    }

    private var title: String {
        switch filter ?? .all {
        case .all: "Connections"
        case .favorites: "Favorites"
        case .recent: "Recent"
        }
    }

    private var addCard: some View {
        Button { editor = .new() } label: {
            VStack(spacing: 12) {
                Image(systemName: "plus")
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(.secondary)
                Text("Add Connection")
                    .font(.headline)
                Text("Mac Screen Sharing or any VNC server")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 232)
            .background {
                RoundedRectangle(cornerRadius: Theme.cornerRadius)
                    .strokeBorder(.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [5, 5]))
            }
            .contentShape(.rect(cornerRadius: Theme.cornerRadius))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func menu(for profile: ConnectionProfile) -> some View {
        Button { openSession(.saved(profile.id)) } label: {
            Label("Connect", systemImage: "play.fill")
        }
        newWindowButton(.saved(profile.id))
        Divider()
        Button { editor = .edit(profile) } label: {
            Label("Edit", systemImage: "pencil")
        }
        Button { profile.isFavorite.toggle() } label: {
            Label(profile.isFavorite ? "Remove from Favorites" : "Add to Favorites",
                  systemImage: profile.isFavorite ? "star.slash" : "star")
        }
        Divider()
        Button(role: .destructive) { pendingDeletion = profile } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    @ViewBuilder
    private func newWindowButton(_ request: SessionRequest) -> some View {
        if supportsMultipleWindows {
            Button { openSession(request, newWindow: true) } label: {
                Label("Open in New Window", systemImage: "macwindow.badge.plus")
            }
        }
    }

    private func delete(_ profile: ConnectionProfile) {
        CredentialStore.removePassword(for: profile.id)
        modelContext.delete(profile)
        try? modelContext.save()
        pendingDeletion = nil
    }
}
