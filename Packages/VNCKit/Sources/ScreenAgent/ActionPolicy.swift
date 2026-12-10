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

    static let destructiveChords: [String] = ["cmd+backspace", "cmd+delete", "shift+delete", "cmd+shift+backspace", "cmd+q", "alt+f4", "option+f4"]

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
        let target = decision.elementID.flatMap { observation.element($0)?.text.lowercased() } ?? ""
        if decision.action == .typeText, let text = decision.text, Self.passwordFieldVisible(observation) {
            // Never let the model invent credentials; text the user supplied still needs a confirmation.
            guard goal.localizedCaseInsensitiveContains(text) else {
                return .deny("a password field is visible – enter passwords and codes yourself")
            }
            return .requireApproval("Type \"\(text)\" while a password field is visible.")
        }
        if [.click, .doubleClick].contains(decision.action),
           let word = Self.riskyWords.first(where: { target.contains($0) }) {
            return .requireApproval("This clicks \"\(target)\" (\(word)).")
        }
        if decision.action == .pressKeys, let keys = decision.keys,
           let chord = KeyChord(parsing: keys), Self.destructiveChords.contains(chord.description) {
            return .requireApproval("The shortcut \(chord) can delete data or close apps.")
        }
        if confirmEveryAction {
            return .requireApproval(decision.summary(in: observation))
        }
        return .allow
    }

    static func passwordFieldVisible(_ observation: ScreenObservation) -> Bool {
        observation.elements.contains { element in
            let text = element.text.lowercased()
            return text.contains("password") || text.contains("passcode") || text.contains("パスワード")
                || text.contains("verification code") || text.contains("認証コード")
        }
    }
}
