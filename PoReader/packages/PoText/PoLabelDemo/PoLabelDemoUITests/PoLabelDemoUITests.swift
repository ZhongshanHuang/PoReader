//
//  PoLabelDemoUITests.swift
//  PoLabelDemoUITests
//
//  Created by HzS on 2024/3/11.
//

import XCTest

final class PoLabelDemoUITests: XCTestCase {

    override func setUpWithError() throws {
        // Put setup code here. This method is called before the invocation of each test method in the class.

        // In UI tests it is usually best to stop immediately when a failure occurs.
        continueAfterFailure = false

        // In UI tests it’s important to set the initial state - such as interface orientation - required for your tests before they run. The setUp method is a good place to do this.
    }

    override func tearDownWithError() throws {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
    }

    @MainActor
    func testExpandCustomToken() {
        let app = XCUIApplication()
        app.launch()
        app.cells["customTailTruncationToken"].tap()
        let label = app.descendants(matching: .any)["example-Custom tail"].firstMatch
        XCTAssertTrue(label.waitForExistence(timeout: 5))
        let collapsed = NSPredicate(format: "label ENDSWITH 'more'")
        expectation(for: collapsed, evaluatedWith: label)
        waitForExpectations(timeout: 4)
        let originalHeight = label.frame.height
        label.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        expectation(for: NSPredicate(format: "label ENDSWITH 'END'"), evaluatedWith: label)
        waitForExpectations(timeout: 4)
        XCTAssertGreaterThan(label.frame.height, originalHeight)
    }

    @MainActor
    func testAttachmentCanToggle() {
        let app = XCUIApplication()
        app.launch()
        app.cells["attachment"].tap()
        let toggle = app.switches.firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 4))
        let before = toggle.value as? String
        toggle.tap()
        XCTAssertNotEqual(toggle.value as? String, before)
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, before)
    }

    func testLaunchPerformance() throws {
        // This measures how long it takes to launch your application.
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            XCUIApplication().launch()
        }
    }
}
