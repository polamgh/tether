import XCTest

/// The microphone beside a message. The speech itself comes from a file given in TEST_RUNNER_DICTATION_FILE (raw 16 kHz mono
/// float, English); without one the test is skipped, since the repository holds no recording.
final class DictationUITests: TetherUITestCase {
    func testSpokenWordsBecomeTheMessageAndAreNotSent() throws {
        guard let file = ProcessInfo.processInfo.environment["DICTATION_FILE"] else { throw XCTSkip("no DICTATION_FILE") }
        launch(["-DictationFile", file])
        openTab("Messages")
        tap(text("Sara Ahmadi"))
        let mic = wait(element("dictate.thread"))
        let field = element("thread.composer")
        mic.tap()
        expect(field, contains: "umbrella")
        shot("Dictating")
        XCTAssertFalse(element("thread.send").isEnabled, "the words may still change")
        mic.tap()
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: element("thread.send"))
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 15), .completed)
        XCTAssertTrue((field.value as? String ?? "").contains("red umbrella?"), "\(field.value ?? "")")
        shot("Dictated")
    }

    private func expect(_ e: XCUIElement, contains s: String) {
        let x = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS[c] %@", s), object: e)
        XCTAssertEqual(XCTWaiter.wait(for: [x], timeout: 30), .completed, "\(e.value ?? "")")
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }
}
