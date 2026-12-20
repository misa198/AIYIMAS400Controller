//
//  AIYIMA_S400_ControllerUITests.swift
//  AIYIMA S400 ControllerUITests
//
//  Created by Thành Vũ on 21/12/26.
//

import XCTest

final class AIYIMA_S400_ControllerUITests: XCTestCase {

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
    func testExample() throws {
        // UI tests must launch the application that they test.
        let app = XCUIApplication()
        app.launch()

        // Use XCTAssert and related functions to verify your tests produce the correct results.
        // XCUIAutomation Documentation
        // https://developer.apple.com/documentation/xcuiautomation
    }

    @MainActor
    func testTabLayoutStaysStable() throws {
        let app = XCUIApplication()
        app.launch()
        let tabs = ["Controls", "DSP / EQ", "Bluetooth", "Settings"].map {
            app.descendants(matching: .any).matching(identifier: $0).firstMatch
        }
        for tab in tabs { XCTAssertTrue(tab.waitForExistence(timeout: 5)) }
        let frames = tabs.map(\.frame)
        for index in [1, 2, 3, 0, 2, 0] {
            tabs[index].click()
            if index == 2 {
                XCTAssertTrue(app.staticTexts["Bluetooth LE diagnostics"].waitForExistence(timeout: 5))
                app.buttons["Refresh"].click()
                XCTAssertTrue(app.staticTexts["Bluetooth LE diagnostics"].exists)
            } else if index == 3 {
                XCTAssertTrue(app.staticTexts["Quick access to volume and sound modes from the menu bar."].waitForExistence(timeout: 5))
            }
            for (tab, initial) in zip(tabs, frames) {
                XCTAssertEqual(tab.frame.midX, initial.midX, accuracy: 1)
                XCTAssertEqual(tab.frame.midY, initial.midY, accuracy: 1)
            }
        }
    }

    @MainActor
    func testLaunchPerformance() throws {
        // This measures how long it takes to launch your application.
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            XCUIApplication().launch()
        }
    }
}
