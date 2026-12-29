import XCTest

/// The app without an Android phone: Nearby first, and "Try the demo", as an App Review reviewer would see it.
/// These start without the debug demo data.
final class NearbyUITests: TetherUITestCase {

    private func launchUnpaired() {
        let app = XCUIApplication()
        app.launchArguments = ["-TetherDemoQuiet", "-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-nearbyOn", "NO"]
        app.launch()
        self.app = app
    }

    func testFirstLaunchShowsNearbyAndNoAndroidTabs() {
        launchUnpaired()
        wait(button("nearby.turnOn"), "the first screen is not Nearby's introduction")
        XCTAssertTrue(app.tabBars.buttons["Link"].exists)
        XCTAssertFalse(app.tabBars.buttons["Keypad"].exists, "a tab that needs an Android phone shows without one")
    }

    func testDemoShowsEverythingAndLeaves() {
        launchUnpaired()
        openTab("Link")
        tap(scrollTo(button("link.demo")))
        wait(conversation(1), "the demo has no conversations")
        // A person nearby answers.
        tap(element("messages.nearby"))
        tap(element("nearby.friend"))
        let field = wait(element("nearby.text"))
        field.tap()
        field.typeText("Hello")
        tap(button("nearby.send"))
        wait(text("Got it: “Hello”"), "the demo friend did not answer")
        // And takes a call.
        tap(button("nearby.call"))
        tap(button("nearby.end"))
        waitGone(element("nearby.end"))
        // A call through the made-up Android phone connects and ends.
        openTab("Keypad")
        for k in "15550101" { tap(button("key.\(k)")) }
        tap(button("keypad.call"))
        tap(button("incall.end"))
        waitGone(element("incall.end"))
        tap(button("demo.leave"))
        wait(button("nearby.turnOn"), "leaving the demo did not return to the start")
    }

    func testAboutShowsTheLicences() {
        launchUnpaired()
        openTab("Link")
        tap(scrollTo(element("link.about")))
        tap(scrollTo(element("about.licences")))
        wait(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'The Tether authors'")).firstMatch, "Tether's licence is not shown")
    }
}
