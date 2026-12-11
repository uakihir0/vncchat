import Foundation

/// The next step chosen by the model. Model-agnostic so the loop can be tested with scripted models.
public struct AgentDecision: Sendable, Equatable {
    public enum Action: String, Sendable, CaseIterable, Codable {
        case click, doubleClick, rightClick, typeText, pressKeys, openApp, scroll, drag, wait, done, askUser
    }

    public var action: Action
    /// Short reasoning shown to the user.
    public var thought: String
    /// OCR element to act on (preferred over coordinates).
    public var elementID: Int?
    /// Target on the 0...1000 grid when no element fits.
    public var x: Int?
    public var y: Int?
    /// Drag destination on the 0...1000 grid.
    public var toX: Int?
    public var toY: Int?
    /// Text to type, or the app name for `openApp`.
    public var text: String?
    /// Key chord such as "cmd+space".
    public var keys: String?
    /// Wheel steps, positive = down.
    public var scrollAmount: Int?
    /// Final answer or question for the user.
    public var message: String?

    public init(
        action: Action, thought: String = "", elementID: Int? = nil, x: Int? = nil, y: Int? = nil,
        toX: Int? = nil, toY: Int? = nil, text: String? = nil, keys: String? = nil,
        scrollAmount: Int? = nil, message: String? = nil
    ) {
        self.action = action
        self.thought = thought
        self.elementID = elementID
        self.x = x
        self.y = y
        self.toX = toX
        self.toY = toY
        self.text = text
        self.keys = keys
        self.scrollAmount = scrollAmount
        self.message = message
    }

    /// App to open for `openApp`: models put it in `text`, sometimes in `message`.
    public var appName: String? {
        [text, message].lazy.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
    }

    /// Human readable summary, e.g. `Click "Create Account"`.
    public func summary(in observation: ScreenObservation?) -> String {
        let target: String = {
            if let id = elementID, let element = observation?.element(id) { return "\"\(element.text)\"" }
            if let x, let y { return "(\(x), \(y))" }
            return ""
        }()
        switch action {
        case .click: return "Click \(target)"
        case .doubleClick: return "Double-click \(target)"
        case .rightClick: return "Right-click \(target)"
        case .typeText: return target.isEmpty ? "Type \"\(text ?? "")\"" : "Type \"\(text ?? "")\" into \(target)"
        case .pressKeys: return "Press \(keys ?? "")"
        case .openApp: return "Open \"\(appName ?? "")\""
        case .scroll: return "Scroll \((scrollAmount ?? 0) >= 0 ? "down" : "up") \(abs(scrollAmount ?? 0))"
        case .drag: return "Drag \(target) to (\(toX ?? 0), \(toY ?? 0))"
        case .wait: return "Wait"
        case .done: return "Done"
        case .askUser: return "Ask"
        }
    }
}

/// A step that was executed, kept as short-term memory for the next decision.
public struct ActionRecord: Sendable, Equatable {
    public var step: Int
    public var summary: String
    public var outcome: String
    public var screenChanged: Bool
}
