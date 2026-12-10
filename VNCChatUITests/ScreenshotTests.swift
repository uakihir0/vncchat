import XCTest

/// Captures the screenshots in `docs/screenshots`.
///
/// Skipped unless `SCREENSHOT_DIR` is set, e.g.
/// `TEST_RUNNER_SCREENSHOT_DIR=/tmp/shots TEST_RUNNER_SCREENSHOT_PREFIX=ipad xcodebuild test -only-testing:VNCChatUITests/ScreenshotTests ...`
final class ScreenshotTests: XCTestCase {
    private var directory: URL!
    private var prefix = "device"

    override func setUpWithError() throws {
        continueAfterFailure = true
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["SCREENSHOT_DIR"] else { throw XCTSkip("SCREENSHOT_DIR not set") }
        directory = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        prefix = environment["SCREENSHOT_PREFIX"] ?? prefix
    }

    private var app: XCUIApplication?

    @MainActor
    private func capture(_ name: String) {
        // Multi-display simulators (iPhone Duo): ask the host to grab the right display with
        // `simctl io --display`, because XCUIScreen only sees the primary (cover) display.
        if ProcessInfo.processInfo.environment["SCREENSHOT_EXTERNAL"] == "1" {
            let request = directory.appendingPathComponent("\(prefix)-\(name).request")
            let image = directory.appendingPathComponent("\(prefix)-\(name).png")
            try? FileManager.default.removeItem(at: image)
            FileManager.default.createFile(atPath: request.path, contents: nil)
            let deadline = Date().addingTimeInterval(30)
            while !FileManager.default.fileExists(atPath: image.path), Date() < deadline {
                Thread.sleep(forTimeInterval: 0.2)
            }
            return
        }
        #if os(macOS)
        // Only the app's frontmost window, never the rest of the desktop.
        guard let window = app?.windows.firstMatch, window.exists else { return }
        let data = window.screenshot().pngRepresentation
        #else
        let data = XCUIScreen.main.screenshot().pngRepresentation
        #endif
        try? data.write(to: directory.appendingPathComponent("\(prefix)-\(name).png"))
    }

    @MainActor
    private func launch(_ arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-HideTips", "YES", "-ai.mode", "agent", "-ApplePersistenceIgnoreState", "YES"] + arguments
        if let appearance = ProcessInfo.processInfo.environment["SCREENSHOT_APPEARANCE"] {
            app.launchArguments += ["-app.appearance", appearance]
        }
        app.launch()
        self.app = app
        return app
    }

    @MainActor
    private func waitForSession(_ app: XCUIApplication) {
        _ = app.descendants(matching: .any)["Remote screen of VNCChat Demo"].waitForExistence(timeout: 20)
        sleep(2)
    }

    @MainActor
    private func showAssistantIfNeeded(_ app: XCUIApplication) {
        if !app.buttons["Ask"].waitForExistence(timeout: 2) {
            app.buttons["Assistant"].tap()
            _ = app.buttons["Ask"].waitForExistence(timeout: 5)
        }
        sleep(1)
    }

    @MainActor
    func test1_Library() {
        let app = launch()
        _ = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Demo Desktop, Built-in'")).firstMatch.waitForExistence(timeout: 10)
        sleep(2)
        capture("01-library")

        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Add Connection'")).firstMatch.tap()
        sleep(2)
        capture("02-new-connection")
        app.buttons["Cancel"].firstMatch.tap()
        sleep(1)

        if app.buttons["Settings"].exists {
            app.buttons["Settings"].tap()
            sleep(2)
            capture("03-settings")
        }
    }

    @MainActor
    func test2_SessionAndAgent() {
        let app = launch(["-OpenSession", "demo"])
        waitForSession(app)
        // The session on its own first (large screens show the assistant by default).
        if app.buttons["Ask"].waitForExistence(timeout: 2) {
            app.buttons["Assistant"].tap()
            sleep(1)
        }
        capture("04-session")
        showAssistantIfNeeded(app)
        capture("05-assistant-agent")

        let task = app.buttons["Create an account named Alice with alice@example.com"]
        guard task.waitForExistence(timeout: 5) else { return }
        task.tap()
        sleep(9)
        capture("06-agent-running")
        // The on-device model usually finishes the demo task in well under a minute.
        _ = app.staticTexts["Done"].waitForExistence(timeout: 120)
        sleep(2)
        capture("07-agent-done")
    }

    @MainActor
    func test3_Ask() {
        let app = launch(["-OpenSession", "demo"])
        waitForSession(app)
        showAssistantIfNeeded(app)
        app.buttons["Ask"].tap()
        let question = app.buttons["What's on this screen?"]
        guard question.waitForExistence(timeout: 5) else { return }
        question.tap()
        // Wait for the streamed answer to settle.
        sleep(20)
        capture("08-ask")
    }

    @MainActor
    func test4_Approval() {
        let app = launch(["-OpenSession", "demo", "-ai.confirmActions", "YES"])
        waitForSession(app)
        showAssistantIfNeeded(app)
        let task = app.buttons["Subscribe to the newsletter"]
        guard task.waitForExistence(timeout: 5) else { return }
        task.tap()
        _ = app.buttons["Allow"].waitForExistence(timeout: 90)
        sleep(1)
        capture("09-approval")
        app.buttons["Don't Allow"].tap()
    }

    @MainActor
    func test5_GuideAndQuickConnect() {
        let app = launch(["-OpenSession", "demo"])
        waitForSession(app)
        if app.buttons["Gestures and shortcuts"].exists {
            app.buttons["Gestures and shortcuts"].tap()
        } else if app.buttons["More"].exists {
            app.buttons["More"].tap()
            app.buttons["Gestures & Shortcuts"].tap()
        }
        if app.navigationBars["Gestures & Shortcuts"].waitForExistence(timeout: 5) {
            sleep(1)
            capture("10-gestures")
        }
        app.terminate()

        let home = launch()
        let search = home.searchFields.firstMatch
        guard search.waitForExistence(timeout: 10) else { return }
        search.tap()
        search.typeText("192.168.1.20")
        _ = home.staticTexts["Connect to 192.168.1.20"].waitForExistence(timeout: 5)
        sleep(1)
        capture("15-quick-connect")
    }

    @MainActor
    func test6_ConnectionStates() {
        let app = launch(["-OpenSession", "vnc://127.0.0.1:1"])
        _ = app.staticTexts["Connection Failed"].waitForExistence(timeout: 30)
        sleep(1)
        capture("11-connection-failed")
        app.terminate()

        // Requires `vnc-demo-server --port 5901 --password demo123` on the host.
        let secured = launch(["-OpenSession", "vnc://127.0.0.1:5901"])
        _ = secured
        if secured.staticTexts["Authentication"].waitForExistence(timeout: 15) {
            sleep(1)
            capture("12-sign-in")
        }
    }

    #if os(iOS)
    @MainActor
    func test7_Landscape() {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launch(["-OpenSession", "demo"])
        waitForSession(app)
        if app.buttons["Ask"].waitForExistence(timeout: 2) {
            capture("14-landscape-assistant")
            app.buttons["Assistant"].tap()
            sleep(1)
            capture("13-landscape-session")
        } else {
            capture("13-landscape-session")
        }
    }
    #endif
}
