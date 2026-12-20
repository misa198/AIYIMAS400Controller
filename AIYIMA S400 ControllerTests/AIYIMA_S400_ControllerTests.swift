//
//  AIYIMA_S400_ControllerTests.swift
//  AIYIMA S400 ControllerTests
//
//  Created by Thành Vũ on 21/12/26.
//

import XCTest
@testable import AIYIMA_S400_Controller

final class AIYIMA_S400_ControllerTests: XCTestCase {

    override func setUpWithError() throws {
        // Put setup code here. This method is called before the invocation of each test method in the class.
    }

    override func tearDownWithError() throws {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
    }

    func testActivePlaybackGain() {
        let usb = ACPNode(id: 0x83, name: "1:USB Device Gain", type: 15, values: [1, 0, 2048])
        var bluetooth = ACPNode(id: 0x81, name: "1:BT Play Gain", type: 15, values: [0, 0, 4096])
        XCTAssertEqual(ACPNode.activePlaybackGain(in: [bluetooth, usb])?.id, usb.id)
        XCTAssertNil(ACPNode.activePlaybackGain(in: [bluetooth]))
        bluetooth.values[0] = 1
        XCTAssertNil(ACPNode.activePlaybackGain(in: [bluetooth, usb]))
    }

    func testExample() throws {
        // This is an example of a functional test case.
        // Use XCTAssert and related functions to verify your tests produce the correct results.
        // Any test you write for XCTest can be annotated as throws and async.
        // Mark your test throws to produce an unexpected failure when your test encounters an uncaught error.
        // Mark your test async to allow awaiting for asynchronous code to complete. Check the results with assertions afterwards.
        // XCTest Documentation
        // https://developer.apple.com/documentation/xctest
    }

    func testPerformanceExample() throws {
        // This is an example of a performance test case.
        self.measure {
            // Put the code you want to measure the time of here.
        }
    }

}
