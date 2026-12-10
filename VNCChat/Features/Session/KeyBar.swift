import RFB
import SwiftUI

/// Glass bar with keys a touch keyboard lacks: modifiers (sticky), Esc, Tab, arrows, F-keys.
struct KeyBar: View {
    @Bindable var model: SessionModel
    @Bindable var controller: RemoteScreenController

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    Button {
                        controller.softwareKeyboardVisible.toggle()
                    } label: {
                        Image(systemName: controller.softwareKeyboardVisible ? "keyboard.chevron.compact.down" : "keyboard")
                    }
                    .accessibilityLabel(controller.softwareKeyboardVisible ? "Hide keyboard" : "Show keyboard")

                    ForEach(KeyModifier.allCases, id: \.self) { modifier in
                        modifierButton(modifier)
                    }

                    keyButton("esc", KeySym.escape)
                    keyButton("tab", KeySym.tab)
                    keyButton("⌫", KeySym.backSpace)
                    keyButton("↩︎", KeySym.returnKey)
                    keyButton("←", KeySym.left)
                    keyButton("↑", KeySym.up)
                    keyButton("↓", KeySym.down)
                    keyButton("→", KeySym.right)

                    Menu {
                        ForEach(1...12, id: \.self) { n in
                            Button("F\(n)") { model.userPress(KeySym.function(n)) }
                        }
                        Divider()
                        Button("Home") { model.userPress(KeySym.home) }
                        Button("End") { model.userPress(KeySym.end) }
                        Button("Page Up") { model.userPress(KeySym.pageUp) }
                        Button("Page Down") { model.userPress(KeySym.pageDown) }
                        Button("Forward Delete") { model.userPress(KeySym.delete) }
                        Divider()
                        Button("Ctrl + Alt + Delete") { model.userPress(KeySym.delete, modifiers: [.control, .option]) }
                        Button("Spotlight (⌘ Space)") { model.userPress(KeySym.space, modifiers: [.command]) }
                        Button("App Switcher (⌘ Tab)") { model.userPress(KeySym.tab, modifiers: [.command]) }
                    } label: {
                        Text("fn")
                    }

                    Button { model.typeLocalClipboard() } label: {
                        Image(systemName: "text.insert")
                    }
                    .accessibilityLabel("Type clipboard text")
                }
                .buttonStyle(.glass)
                .font(.callout.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
            .scrollIndicators(.hidden)
        }
    }

    @ViewBuilder
    private func modifierButton(_ modifier: KeyModifier) -> some View {
        let active = model.stickyModifiers.contains(modifier)
        let button = Button { model.toggleSticky(modifier) } label: {
            Text(modifier.symbol).frame(minWidth: 22)
        }
        .accessibilityLabel(modifier.rawValue.capitalized)
        .accessibilityAddTraits(active ? .isSelected : [])
        if active {
            button.buttonStyle(.glassProminent)
        } else {
            button.buttonStyle(.glass)
        }
    }

    private func keyButton(_ title: String, _ keysym: UInt32) -> some View {
        Button(title) { model.userPress(keysym) }
            .accessibilityLabel(title)
    }
}

extension KeyModifier {
    var symbol: String {
        switch self {
        case .shift: "⇧"
        case .control: "⌃"
        case .option: "⌥"
        case .command: "⌘"
        }
    }
}
