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
                .opaqueSheetBackground()
        }
        #if os(iOS)
        .sheet(isPresented: $showsSettings) {
            NavigationStack { SettingsView() }
                .opaqueSheetBackground()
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
        #if DEBUG && os(macOS)
        .onTourCommand { command in
            switch command {
            case .showEditor: editor = .new()
            case .hideEditor: editor = nil
            case .search(let text): searchText = text
            default: break
            }
        }
        #endif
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

    /// A host typed into the search field, offered as a one-tap connection.
    private var quickConnectRequest: SessionRequest? {
        let text = searchText.trimmingCharacters(in: .whitespaces)
        // Saved connections win: only offer an address when nothing matches.
        guard visibleProfiles.isEmpty else { return nil }
        guard !text.isEmpty, !text.contains(" "),
              text.contains(".") || text.contains(":") || text.lowercased() == "localhost" else { return nil }
        let link = text.lowercased().hasPrefix("vnc://") ? text : "vnc://\(text)"
        if case .address(let host, let port, let user)? = SessionRequest(link: link) {
            // Treat small ports as VNC display numbers, as in the editor.
            let (_, parsedPort) = ConnectionEditorView.parse(host: text, defaultPort: port)
            return .address(host: host, port: parsedPort, username: user)
        }
        return nil
    }

    @ViewBuilder
    private var quickConnectCard: some View {
        if let request = quickConnectRequest, case .address(let host, let port, let username) = request {
            let label = HStack(spacing: 14) {
                Image(systemName: "bolt.horizontal")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Connect to \(request.displayName)")
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("Quick connect without saving")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            let buttons = HStack(spacing: 10) {
                Button("Save…") {
                    editor = .new(host: port == 5900 ? host : "\(SessionRequest.bracketed(host)):\(port)", username: username)
                }
                .buttonStyle(.glass)
                // Return in the search field also connects (see `onSubmit(of: .search)`).
                Button("Connect") { openSession(request) }
                    .buttonStyle(.glassProminent)
            }
            .fixedSize()
            // One row when it fits, otherwise the buttons go below the address.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) {
                    label
                    Spacer(minLength: 12)
                    buttons
                }
                VStack(alignment: .leading, spacing: 12) {
                    label
                    buttons.frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .padding(16)
            .glassEffect(.regular, in: .rect(cornerRadius: Theme.cornerRadius))
            .padding(.horizontal, 24)
            .padding(.top, 8)
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if visibleProfiles.isEmpty, searchText.isEmpty {
            switch filter ?? .all {
            case .favorites:
                ContentUnavailableView("No Favorites", systemImage: "star",
                                       description: Text("Mark a connection as a favorite from its context menu."))
                    .padding(.top, 40)
            case .recent:
                ContentUnavailableView("No Recent Connections", systemImage: "clock",
                                       description: Text("Connections you open appear here."))
                    .padding(.top, 40)
            case .all:
                EmptyView()
            }
        } else if visibleProfiles.isEmpty, quickConnectRequest == nil {
            ContentUnavailableView.search(text: searchText)
                .padding(.top, 40)
        }
    }

    private var grid: some View {
        ScrollView {
            quickConnectCard
            emptyState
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
                if (filter ?? .all) == .all, searchText.isEmpty {
                    addCard
                }
            }
            .padding(24)
        }
        .scrollContentBackground(.hidden)
        .background(AppBackground())
        .navigationTitle(title)
        .searchable(text: $searchText, prompt: "Search or enter an address")
        .onSubmit(of: .search) {
            if let request = quickConnectRequest { openSession(request) }
        }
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
