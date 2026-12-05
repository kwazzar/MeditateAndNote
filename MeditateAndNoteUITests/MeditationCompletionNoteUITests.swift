//
//  MeditationCompletionNoteUITests.swift
//  MeditateAndNoteUITests
//
//  Regression: a note opened from the post-meditation "Well Done" screen
//  must close to Home, not back to that completion screen.
//

import XCTest

@MainActor
final class MeditationCompletionNoteUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        await MainActor.run {
            continueAfterFailure = false
            app = XCUIApplication()
            app.launch()
        }
        try await super.setUp()
    }

    override func tearDown() async throws {
        await MainActor.run {
            app = nil
        }
        try await super.tearDown()
    }

    func testNoteFromCompletionReturnsHome() {
        // Fresh installs start on onboarding.
        let skip = app.buttons["Skip"]
        if skip.waitForExistence(timeout: 15) {
            skip.tap()
        }

        // The big meditate button on Home has no accessibility label, so tap
        // the middle of the screen where it sits.
        let home = app.buttons["Home"]
        XCTAssertTrue(home.waitForExistence(timeout: 20), "Tab bar should render")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()

        let wheel = app.pickerWheels.element
        XCTAssertTrue(wheel.waitForExistence(timeout: 10), "Duration picker should show")
        wheel.adjust(toPickerWheelValue: "1 minute")
        app.buttons["Start Meditation"].tap()

        // 3 s countdown + 60 s session, then the ring turns into "Done".
        let done = app.buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 90), "Session should finish")
        done.tap()

        XCTAssertTrue(app.staticTexts["Well Done!"].waitForExistence(timeout: 10))
        app.buttons["Write a Note"].tap()

        let titleField = app.textFields["Title"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 8), "Editor should open")
        titleField.tap()
        titleField.typeText("After meditation")

        let back = app.buttons["noteEditorBackButton"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()

        XCTAssertTrue(titleField.waitForNonExistence(timeout: 8), "Editor should close")
        XCTAssertFalse(app.staticTexts["Well Done!"].exists,
                       "Closing the note must not land back on the completion screen")
        XCTAssertTrue(app.buttons["Home"].exists, "Should be on the tabbed Home screen")
    }
}

private extension XCUIElement {
    func waitForNonExistence(timeout: TimeInterval) -> Bool {
        let predicate = NSPredicate(format: "exists == false")
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: self)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }
}
