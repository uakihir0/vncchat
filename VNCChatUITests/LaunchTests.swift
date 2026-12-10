import XCTest

final class LaunchTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testHomeShowsDemoAndOpensSession() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-HideTips", "YES"]
        app.launch()
        let demo = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Demo Desktop, Built-in'")).firstMatch
        XCTAssertTrue(demo.waitForExistence(timeout: 10))
        demo.tap()
        XCTAssertTrue(app.otherElements["Remote screen of VNCChat Demo"].waitForExistence(timeout: 10)
                      || app.descendants(matching: .any)["Remote screen of VNCChat Demo"].waitForExistence(timeout: 5))
        app.buttons["Disconnect"].tap()
        XCTAssertTrue(demo.waitForExistence(timeout: 10))
    }

    @MainActor
    func testAssistantCanBeShownAndSwitchModes() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-OpenSession", "demo", "-HideTips", "YES", "-ai.mode", "agent"]
        app.launch()
        let screen = app.descendants(matching: .any)["Remote screen of VNCChat Demo"]
        XCTAssertTrue(screen.waitForExistence(timeout: 15))

        let agentPrompt = app.staticTexts["Tell the agent what to do"]
        if !agentPrompt.waitForExistence(timeout: 2) {
            // Compact screens keep the assistant hidden until requested (sheet on iPhone).
            app.buttons["Assistant"].tap()
        }
        XCTAssertTrue(agentPrompt.waitForExistence(timeout: 10))

        app.buttons["Ask"].tap()
        XCTAssertTrue(app.staticTexts["Ask about the remote screen"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["What's on this screen?"].exists)
    }
}

extension LaunchTests {
    @MainActor
    func testQuickConnectFromSearch() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-HideTips", "YES"]
        app.launch()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("192.168.1.20:1")
        XCTAssertTrue(app.staticTexts["Connect to 192.168.1.20:5901"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testGestureGuideOpens() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-OpenSession", "demo", "-HideTips", "YES", "-ai.mode", "agent"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["Remote screen of VNCChat Demo"].waitForExistence(timeout: 15))
        if app.buttons["Gestures and shortcuts"].exists {
            app.buttons["Gestures and shortcuts"].tap()
        } else {
            app.buttons["More"].tap()
            app.buttons["Gestures & Shortcuts"].tap()
        }
        XCTAssertTrue(app.navigationBars["Gestures & Shortcuts"].waitForExistence(timeout: 5))
    }
}
