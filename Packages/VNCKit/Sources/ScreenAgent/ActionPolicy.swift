import Foundation

/// Decides whether an action may run automatically. The model never grants itself permission.
public struct ActionPolicy: Sendable {
    public enum Verdict: Sendable, Equatable {
        case allow
        case requireApproval(String)
        case deny(String)
    }

    /// Require approval for every input action.
    public var confirmEveryAction: Bool

    public init(confirmEveryAction: Bool = false) {
        self.confirmEveryAction = confirmEveryAction
    }

    static let riskyWords = [
        "delete", "remove", "erase", "trash", "format", "uninstall", "install", "buy", "purchase", "pay", "order",
        "checkout", "send", "submit payment", "transfer", "shut down", "shutdown", "restart", "log out", "sign out",
        "empty", "reset", "削除", "消去", "購入", "支払", "送信", "注文", "アンインストール", "インストール", "再起動", "ゴミ箱",
    ]

    /// Shortcuts that delete data or quit apps.
    static let destructiveChords: [KeyChord] = [
        "cmd+backspace", "cmd+delete", "cmd+shift+backspace", "cmd+option+backspace", "shift+delete",
        "cmd+q", "cmd+option+q", "alt+f4", "ctrl+shift+delete", "cmd+shift+q",
    ].compactMap(KeyChord.init(parsing:))

    static func isDestructive(_ chord: KeyChord) -> Bool {
        destructiveChords.contains { Set($0.modifiers) == Set(chord.modifiers) && $0.keysym == chord.keysym }
    }

    public func evaluate(_ decision: AgentDecision, observation: ScreenObservation, goal: String = "") -> Verdict {
        switch decision.action {
        case .done, .askUser, .wait:
            return .allow
        default:
            break
        }
        if let id = decision.elementID, observation.element(id) == nil {
            return .deny("element [\(id)] does not exist on the current screen")
        }
        let target = Self.targetText(decision, observation: observation)
        let passwordVisible = Self.passwordFieldVisible(observation)
        if decision.action == .typeText, let text = decision.text, passwordVisible {
            // Never let the model invent credentials; a password the user spelled out still needs confirmation.
            guard Self.goalProvidesSecret(text, goal: goal) else {
                return .deny("a password field is visible – enter passwords and codes yourself")
            }
            return .requireApproval("Type \"\(text)\" while a password field is visible.")
        }
        // The app name is typed too, and lands in the focused field if the launcher doesn't open.
        if decision.action == .openApp, passwordVisible {
            return .deny("a password field is visible – enter passwords and codes yourself")
        }
        // Every action that clicks something (typeText with a target clicks the field first).
        let clicks: Set<AgentDecision.Action> = [.click, .doubleClick, .rightClick, .drag, .typeText]
        if clicks.contains(decision.action), let word = Self.riskyWords.first(where: { target.contains($0) }) {
            return .requireApproval("This clicks \"\(target)\" (\(word)).")
        }
        if decision.action == .pressKeys, let keys = decision.keys, let steps = KeyStep.parseSequence(keys) {
            for step in steps {
                switch step {
                case .chord(let chord):
                    if Self.isDestructive(chord) {
                        return .requireApproval("The shortcut \(chord) can delete data or close apps.")
                    }
                    if passwordVisible, chord.modifiers.isEmpty, chord.keyName.count == 1 {
                        return .deny("a password field is visible – enter passwords and codes yourself")
                    }
                case .text:
                    if passwordVisible {
                        return .deny("a password field is visible – enter passwords and codes yourself")
                    }
                }
            }
        }
        if confirmEveryAction {
            return .requireApproval(decision.summary(in: observation))
        }
        return .allow
    }

    /// Text of the element the action targets, by ID or by the element under its x/y point.
    static func targetText(_ decision: AgentDecision, observation: ScreenObservation) -> String {
        if let id = decision.elementID, let element = observation.element(id) { return element.text.lowercased() }
        if let x = decision.x, let y = decision.y, let point = observation.pixelPoint(normalizedX: x, y: y) {
            let hit = observation.elements
                .filter { $0.frame.insetBy(dx: -12, dy: -8).contains(point) }
                .min { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
            return hit?.text.lowercased() ?? ""
        }
        return ""
    }

    /// The goal must explicitly hand over the secret, e.g. `password "s3cret"` or `パスワードは s3cret`.
    static func goalProvidesSecret(_ text: String, goal: String) -> Bool {
        let lowered = goal.lowercased()
        let mentionsSecret = ["password", "passcode", "pin", "code", "パスワード", "暗証", "コード"].contains { lowered.contains($0) }
        let tokens = goal.components(separatedBy: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'“”「」:：,、。")))
        return mentionsSecret && text.count >= 4 && tokens.contains(text)
    }

    static func passwordFieldVisible(_ observation: ScreenObservation) -> Bool {
        observation.elements.contains { element in
            let text = element.text.lowercased()
            return text.contains("password") || text.contains("passcode") || text.contains("パスワード")
                || text.contains("verification code") || text.contains("認証コード")
        }
    }
}
