import XCTest

final class CaptureTests: XCTestCase {
    let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
        app.launchArguments = ["-autoSyncEnabled", "NO", "-useGemini", "NO"]
        app.launch()
    }

    func testPersonalNoteSurvivesRelaunchAndCanBeArchivedAndRestored() {
        let title = "Field observation " + UUID().uuidString.prefix(8)
        app.buttons["Capture a source"].tap()
        app.buttons["Personal note"].tap()
        let editor = app.textViews.firstMatch
        editor.tap()
        editor.typeText(title)
        app.buttons["Save"].tap()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'source-' AND label CONTAINS %@", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        app.terminate()
        app.launch()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        app.buttons["Source options"].tap()
        app.buttons["Move to archive"].tap()
        app.buttons["Library options"].tap()
        app.buttons["Show archive"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        app.buttons["Source options"].tap()
        app.buttons["Restore to library"].tap()
        app.buttons["Library options"].tap()
        app.buttons["Show library"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
    }

    func testShareExtensionFromSafari() throws {
        let suffix = "notesapp-" + UUID().uuidString.lowercased().prefix(8)
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        safari.open(URL(string: "https://example.org/?" + suffix)!)
        if safari.buttons["Continue"].waitForExistence(timeout: 2) { safari.buttons["Continue"].tap() }
        var share = safari.buttons["Share"].firstMatch
        if !share.waitForExistence(timeout: 5) {
            let more = safari.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'More'")).firstMatch
            if more.exists { more.tap() }
            share = safari.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Share'")).firstMatch
        }
        XCTAssertTrue(share.waitForExistence(timeout: 6), safari.debugDescription)
        share.tap()
        let save = safari.descendants(matching: .any).matching(NSPredicate(format: "label == 'Save to NotesApp' OR label == 'NotesApp'")).firstMatch
        if !save.waitForExistence(timeout: 2) {
            let apps = safari.collectionViews.firstMatch
            if apps.exists { apps.swipeLeft() }
            if !save.exists {
                let more = safari.buttons.matching(NSPredicate(format: "label == 'More'")).firstMatch
                if more.exists { more.tap() }
            }
        }
        XCTAssertTrue(save.waitForExistence(timeout: 5), safari.debugDescription)
        save.tap()
        app.activate()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText(String(suffix))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'source-' AND label CONTAINS 'example.org'")).firstMatch.waitForExistence(timeout: 12), app.debugDescription)
    }
}
