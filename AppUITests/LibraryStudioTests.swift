import XCTest
import CoreGraphics

final class LibraryStudioTests: XCTestCase {
    @MainActor func testSearchNotebookAndVisibleGraphAfterZoomAndFit() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-autoSyncEnabled", "NO", "-useGemini", "NO", "-notebooksForAllSources", "YES", "-showVisualNotebooks", "YES", "-libraryShowsCards", "YES"]
        app.launch()
        let marker = "Study" + UUID().uuidString.prefix(6)
        for label in ["method", "finding"] {
            app.buttons["Capture a source"].firstMatch.tap()
            app.buttons["Personal note"].tap()
            let editor = app.textViews.firstMatch
            editor.tap(); editor.typeText(marker + " " + label)
            let tags = app.textFields["Separate tags with commas"].firstMatch
            tags.tap(); tags.typeText("studio verification")
            app.buttons["Save"].firstMatch.tap()
            XCTAssertTrue(app.buttons["Capture a source"].firstMatch.waitForExistence(timeout: 12))
        }
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap(); search.typeText(marker + "\n")
        let source = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'source-' AND label CONTAINS %@", marker)).firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 8))
        source.tap()
        let notebook = app.buttons["Open visual notebook"].firstMatch
        XCTAssertTrue(notebook.waitForExistence(timeout: 5))
        notebook.tap()
        let generate = app.buttons["generate-notebook"]
        XCTAssertTrue(generate.waitForExistence(timeout: 8))
        generate.tap()
        XCTAssertTrue(app.staticTexts["PNG ready to share."].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Share PNG"].exists)
        attach(app.screenshot(), as: "Generated visual notebook")
        app.buttons["Close visual notebook"].tap()
        let reader = app.buttons["Close source reader"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: reader)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed)
        reader.tap()
        app.terminate()
        app.launch()
        let graphTab = app.tabBars.buttons["Topic graph"].firstMatch
        XCTAssertTrue(graphTab.waitForExistence(timeout: 10))
        graphTab.tap()
        let plot = app.descendants(matching: .any).matching(identifier: "graph-plot").firstMatch
        XCTAssertTrue(plot.waitForExistence(timeout: 10))
        XCTAssertGreaterThan(plot.frame.width, 120)
        XCTAssertLessThanOrEqual(plot.frame.maxX, app.frame.maxX + 1)
        XCTAssertGreaterThanOrEqual(plot.frame.minX, app.frame.minX - 1)
        XCTAssertGreaterThan(try coloredPixels(in: plot.screenshot()), 8, "First visible frame should contain community nodes")
        app.buttons["Zoom in"].tap()
        XCTAssertTrue(app.staticTexts["125%"].waitForExistence(timeout: 5))
        let start = plot.coordinate(withNormalizedOffset: .init(dx: 0.12, dy: 0.12))
        start.press(forDuration: 0.2, thenDragTo: plot.coordinate(withNormalizedOffset: .init(dx: 0.88, dy: 0.85)))
        app.buttons["Fit graph"].tap()
        XCTAssertTrue(app.staticTexts["100%"].waitForExistence(timeout: 5))
        XCTAssertGreaterThan(try coloredPixels(in: plot.screenshot()), 8, "Fit should return visible sources")
        attach(app.screenshot(), as: "Knowledge graph after fitting")
    }

    private func attach(_ screenshot: XCUIScreenshot, as name: String) {
        let item = XCTAttachment(screenshot: screenshot); item.name = name; item.lifetime = .keepAlways; add(item)
    }

    private func coloredPixels(in screenshot: XCUIScreenshot) throws -> Int {
        let image = try XCTUnwrap(screenshot.image.cgImage)
        let side = 256
        var rgba = [UInt8](repeating: 0, count: side*side*4)
        return try rgba.withUnsafeMutableBytes { raw in
            let ctx = try XCTUnwrap(CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side*4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            var colored = 0
            for i in stride(from: 0, to: raw.count, by: 4) {
                let red = Int(raw[i]), green = Int(raw[i+1]), blue = Int(raw[i+2])
                if max(red, green, blue) - min(red, green, blue) > 40 { colored += 1 }
            }
            return colored
        }
    }
}
