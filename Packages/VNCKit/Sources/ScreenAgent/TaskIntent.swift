import Foundation

/// Recognises messages that ask the assistant to operate the computer rather than answer a question,
/// so Ask mode can hand them over to the agent.
public enum TaskIntent {
    /// Whether `message` reads like an instruction to do something on the remote computer.
    public static func looksLikeTask(_ message: String) -> Bool {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        return englishCommand(text) || japaneseCommand(text)
    }

    /// Whether a reply from Ask mode tells the user to switch to Agent mode.
    public static func suggestsAgentMode(_ reply: String) -> Bool {
        let lowered = reply.lowercased()
        return ["agent mode", "agent モード", "エージェントモード", "エージェント モード"].contains { lowered.contains($0) }
    }

    private static let politePrefixes = [
        "please ", "pls ", "kindly ", "can you ", "could you ", "would you ", "will you ", "can u ",
        "i want you to ", "i'd like you to ", "go ahead and ", "now ",
    ]

    private static let verbs: Set<String> = [
        "open", "launch", "start", "run", "quit", "close", "click", "double-click", "right-click", "tap", "press",
        "type", "enter", "fill", "write", "search", "google", "browse", "go", "navigate", "visit", "create",
        "add", "delete", "remove", "send", "submit", "install", "uninstall", "download", "upload", "save", "copy",
        "paste", "move", "drag", "scroll", "select", "switch", "turn", "enable", "disable", "log", "sign", "play",
        "pause", "stop", "rename", "empty", "set", "change", "uncheck", "subscribe", "book", "order",
    ]

    private static func englishCommand(_ text: String) -> Bool {
        var lowered = text.lowercased()
        var stripped = true
        while stripped {
            stripped = false
            for prefix in politePrefixes where lowered.hasPrefix(prefix) {
                lowered.removeFirst(prefix.count)
                stripped = true
            }
        }
        guard let first = lowered.split(whereSeparator: { !$0.isLetter && $0 != "-" }).first else { return false }
        return verbs.contains(String(first))
    }

    /// Request forms such as "起動して", "開いてください", "入力してほしい" — but not "開いている" or "開いた".
    private static let japanesePattern = try! NSRegularExpression(pattern: """
        (開いて|開けて|起動して|立ち上げて|クリックして|タップして|押して|入力して|打って|打ち込んで|記入して|閉じて|\
        終了して|検索して|作成して|作って|追加して|送信して|送って|保存して|削除して|消して|インストールして|\
        ダウンロードして|アップロードして|移動して|選択して|コピーして|貼り付けて|ペーストして|書いて|入れて|\
        設定して|変更して|切り替えて|再生して|ログインして|サインインして|スクロールして|操作して|実行して|\
        オンにして|オフにして|登録して|埋めて|アクセスして)(?![いるまたあもは])
        """)

    private static func japaneseCommand(_ text: String) -> Bool {
        japanesePattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}
