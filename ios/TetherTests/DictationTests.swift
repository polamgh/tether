import XCTest
@testable import Tether

final class DictationTests: XCTestCase {
    private func w(_ t: String, _ join: Bool? = nil) -> DictationText.Word { .init(text: t, join: join) }

    func testWordsBecomeText() {
        XCTAssertEqual(DictationText.join([w("سلام،"), w("خوبی؟")]), "سلام، خوبی؟")
        XCTAssertEqual(DictationText.join([w("One."), w("\n", true), w("Two.", true)]), "One.\nTwo.")
        XCTAssertEqual(DictationText.words(#"[{"text":"Hi,","start":0.1,"end":0.2},{"text":"Sara.","start":0.3,"end":0.5}]"#), [w("Hi,"), w("Sara.")])
        XCTAssertEqual(DictationText.words("nonsense"), [])
    }

    func testLiveEvents() {
        var done: [DictationText.Word] = []
        XCTAssertEqual(DictationText.apply(#"[{"type":"partial","open":[{"text":"Hello"}],"tail":[{"text":"the"}]}]"#, to: &done), [w("Hello"), w("the")])
        XCTAssertEqual(done, [])
        XCTAssertEqual(DictationText.apply(#"[{"type":"commit","words":[{"text":"Hello"},{"text":"there."}]},{"type":"eou","at":1.0,"p":0.9}]"#, to: &done), [])
        XCTAssertEqual(done, [w("Hello"), w("there.")])
        XCTAssertNil(DictationText.apply("[]", to: &done), "no news must leave the text alone")
        XCTAssertEqual(DictationText.apply(#"[{"type":"replace","words":[{"text":"Hi."}]}]"#, to: &done), [])
        XCTAssertEqual(done, [w("Hi.")])
    }

    func testDictatedTextFollowsWhatWasTyped() {
        XCTAssertEqual(DictationText.append("سلام", to: ""), "سلام")
        XCTAssertEqual(DictationText.append("there", to: "Hi"), "Hi there")
        XCTAssertEqual(DictationText.append("there", to: "Hi "), "Hi there")
        XCTAssertEqual(DictationText.append("", to: "Hi"), "Hi")
    }

    func testUnsureLanguageTakesTheFullerReading() {
        XCTAssertEqual(DictationText.fuller(persian: [w("سلام")], english: []), "fa")
        XCTAssertEqual(DictationText.fuller(persian: [], english: [w("Hi")]), "en")
        XCTAssertEqual(DictationText.fuller(persian: [], english: []), "fa")
    }

    /// The models are in the app, load, and hear nothing in silence.
    func testEngineLoadsAndSilenceGivesNoText() {
        XCTAssertTrue(SpeechEngine.available)
        let ready = expectation(description: "models"), done = expectation(description: "finished")
        SpeechEngine.shared.start(.automatic, live: { XCTAssertEqual($0, "") }, ready: { XCTAssertTrue($0); ready.fulfill() })
        for _ in 0..<30 { SpeechEngine.shared.push([Float](repeating: 0, count: 1600)) }
        SpeechEngine.shared.finish { XCTAssertEqual($0, ""); done.fulfill() }
        wait(for: [ready, done], timeout: 30)
    }

    func testLoudness() {
        XCTAssertEqual(DictationMic.loudness([]), 0)
        XCTAssertEqual(DictationMic.loudness([Float](repeating: 0, count: 100)), 0)
        XCTAssertEqual(DictationMic.loudness([Float](repeating: 1, count: 100)), 1)
    }
}
