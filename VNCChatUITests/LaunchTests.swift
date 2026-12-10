import XCTest

final class LaunchTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    func testHomeShowsDemoAndOpensSession() throws {
        let app = XCUIApplication()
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
        app.launchArguments += ["-OpenSession", "demo"]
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
