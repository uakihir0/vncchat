import CoreGraphics
import Foundation
import RFB

/// A captured remote screen.
public struct ScreenSnapshot: @unchecked Sendable {
    public let image: CGImage
    /// Increases with every framebuffer update.
    public let frameID: Int
    /// Increases whenever the remote resolution changes; actions planned on an older revision are rejected.
    public let displayRevision: Int

    public init(image: CGImage, frameID: Int, displayRevision: Int) {
        self.image = image
        self.frameID = frameID
        self.displayRevision = displayRevision
    }

    public var width: Int { image.width }
    public var height: Int { image.height }

    /// Share of pixels (sampled on a 4-pixel grid) that differ from `other`; 1 when sizes differ.
    /// Tells a launcher opening apart from a blinking text cursor.
    public func changedFraction(from other: ScreenSnapshot) -> Double {
        if frameID == other.frameID { return 0 }
        guard width == other.width, height == other.height,
              let a = image.dataProvider?.data, let b = other.image.dataProvider?.data,
              image.bytesPerRow == other.image.bytesPerRow, image.bitsPerPixel == other.image.bitsPerPixel,
              image.bitsPerPixel >= 8 else { return 1 }
        let bytesPerPixel = image.bitsPerPixel / 8, bytesPerRow = image.bytesPerRow
        guard CFDataGetLength(a) >= bytesPerRow * height, CFDataGetLength(b) >= bytesPerRow * height,
              let pa = CFDataGetBytePtr(a), let pb = CFDataGetBytePtr(b) else { return 1 }
        var differing = 0, sampled = 0
        for y in stride(from: 0, to: height, by: 4) {
            for x in stride(from: 0, to: width, by: 4) {
                let offset = y * bytesPerRow + x * bytesPerPixel
                sampled += 1
                if memcmp(pa + offset, pb + offset, bytesPerPixel) != 0 { differing += 1 }
            }
        }
        return sampled == 0 ? 0 : Double(differing) / Double(sampled)
    }

    /// Whether both snapshots show exactly the same pixels.
    public func hasSameContent(as other: ScreenSnapshot) -> Bool {
        if frameID == other.frameID { return true }
        guard width == other.width, height == other.height,
              let a = image.dataProvider?.data, let b = other.image.dataProvider?.data,
              CFDataGetLength(a) == CFDataGetLength(b) else { return false }
        return memcmp(CFDataGetBytePtr(a), CFDataGetBytePtr(b), CFDataGetLength(a)) == 0
    }
}

/// Mouse buttons the agent can use.
public enum MouseButton: String, Sendable, Codable {
    case left, right, middle

    var pointerButton: PointerButtons {
        switch self {
        case .left: .left
        case .right: .right
        case .middle: .middle
        }
    }
}

/// A concrete input operation in framebuffer pixel coordinates.
public enum DesktopAction: Sendable, Equatable {
    case click(CGPoint, button: MouseButton, count: Int)
    case drag(from: CGPoint, to: CGPoint)
    case scroll(at: CGPoint, steps: Int)
    case keys(KeyChord)
    case type(String)
    /// Clicks a text field, selects its contents and types `text` over it. Selection uses
    /// `selectAll` when the platform is known, otherwise a triple click.
    case fill(CGPoint, text: String, selectAll: KeyChord?)
    /// Waits, so the remote computer can react (for example while a launcher opens).
    case pause(Duration)
    /// Several actions in order, such as opening an app through the launcher.
    case sequence([DesktopAction])
}

/// The remote computer as seen by the agent. Abstracted so the loop can be tested without a server.
public protocol RemoteDesktop: Sendable {
    func snapshot() async -> ScreenSnapshot?
    func perform(_ action: DesktopAction) async
}

extension RemoteDesktop {
    /// Waits until the screen stops changing (or `timeout` passes) and returns the latest snapshot.
    public func settledSnapshot(quietPeriod: Duration = .milliseconds(450), timeout: Duration = .seconds(3)) async -> ScreenSnapshot? {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        var last = await snapshot()
        var lastChange = clock.now
        while clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(120))
            let current = await snapshot()
            if current?.frameID != last?.frameID {
                last = current
                lastChange = clock.now
            } else if clock.now - lastChange >= quietPeriod {
                break
            }
        }
        return last
    }
}

/// `RemoteDesktop` backed by a live `RFBClient`.
public struct RFBRemoteDesktop: RemoteDesktop {
    public let client: RFBClient

    public init(client: RFBClient) {
        self.client = client
    }

    public func snapshot() async -> ScreenSnapshot? {
        guard let frame = await client.latestFrame() else { return nil }
        return ScreenSnapshot(image: frame.image, frameID: frame.sequence, displayRevision: frame.displayRevision)
    }

    public func perform(_ action: DesktopAction) async {
        await send(action)
        await client.flush()
    }

    private func send(_ action: DesktopAction) async {
        switch action {
        case .click(let point, let button, let count):
            client.click(x: Int(point.x), y: Int(point.y), button: button.pointerButton, count: count)
        case .drag(let from, let to):
            client.drag(fromX: Int(from.x), fromY: Int(from.y), toX: Int(to.x), toY: Int(to.y))
        case .scroll(let point, let steps):
            client.scroll(x: Int(point.x), y: Int(point.y), verticalSteps: steps)
        case .keys(let chord):
            client.press(chord.keysym, modifiers: chord.modifiers)
        case .type(let text):
            client.type(text)
        case .fill(let point, let text, let selectAll):
            if let selectAll {
                client.click(x: Int(point.x), y: Int(point.y))
                client.press(selectAll.keysym, modifiers: selectAll.modifiers)
            } else {
                client.click(x: Int(point.x), y: Int(point.y), count: 3)
            }
            client.type(text)
        case .pause(let duration):
            await client.flush()
            try? await Task.sleep(for: duration)
        case .sequence(let actions):
            for action in actions { await send(action) }
        }
    }
}
