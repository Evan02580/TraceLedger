import UIKit
import XCTest

@testable import TraceLedger

final class DatePageSwipeTests: XCTestCase {
    private let older = Date(timeIntervalSinceReferenceDate: 10)
    private let newer = Date(timeIntervalSinceReferenceDate: 20)

    func testFastSwipesUseNeighborsOfThePageThatJustLanded() throws {
        var swipes = DatePageSwipes()
        func swipe(_ dx: CGFloat) {
            swipes.pan(.began, dx: dx.sign == .minus ? -1 : 1)
            swipes.pan(.changed, dx: dx)
            swipes.pan(.ended, dx: dx)
        }
        swipe(-150)
        let first = try XCTUnwrap(swipes.releasedID)
        swipe(-80)
        swipe(100)
        XCTAssertEqual(swipes.current?.translation, -150)
        XCTAssertEqual(swipes.current?.target(previous: nil, next: older), older)

        swipes.finish(first)
        let second = try XCTUnwrap(swipes.releasedID)
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(swipes.current?.translation, 0)
        XCTAssertEqual(swipes.current?.target(previous: nil, next: newer), newer)
        swipes.finish(first)
        XCTAssertEqual(swipes.releasedID, second)
        swipes.finish(second)
        XCTAssertEqual(swipes.current?.target(previous: older, next: nil), older)
        swipes.finish(try XCTUnwrap(swipes.releasedID))
        XCTAssertNil(swipes.current)
    }

    func testNewestEdgeAndImmediateReverseRemainSeparateGestures() throws {
        var swipes = DatePageSwipes()
        swipes.pan(.began, dx: -1)
        swipes.pan(.ended, dx: -180)
        XCTAssertNil(swipes.current?.target(previous: older, next: nil))
        let first = try XCTUnwrap(swipes.releasedID)
        swipes.pan(.began, dx: 2)
        swipes.pan(.changed, dx: 57)
        swipes.finish(first)
        XCTAssertNil(swipes.releasedID)
        swipes.pan(.changed, dx: 92)
        XCTAssertEqual(swipes.current?.translation, 35)
        swipes.pan(.ended, dx: 108)
        XCTAssertEqual(swipes.current?.advance, true)
        XCTAssertEqual(swipes.current?.target(previous: older, next: nil), older)
    }

    func testChangingDirectionMovesOnlyTheNewNeighbor() throws {
        var swipes = DatePageSwipes()
        swipes.pan(.began, dx: -10)
        swipes.pan(.changed, dx: -120)
        swipes.pan(.changed, dx: 0)
        XCTAssertNil(swipes.current?.target(previous: older, next: newer))
        swipes.pan(.changed, dx: 55)
        XCTAssertEqual(swipes.current?.translation, 55)
        XCTAssertEqual(swipes.current?.target(previous: older, next: newer), older)
        swipes.pan(.ended, dx: 60)
        XCTAssertEqual(swipes.current?.advance, true)
    }

    func testCancelledAndInterruptedGesturesDoNotTurnPages() throws {
        var swipes = DatePageSwipes()
        for (phase, dx) in [(UIGestureRecognizer.State.cancelled, -120.0), (.ended, -44), (.ended, 90)] {
            swipes.pan(.began, dx: -1)
            swipes.pan(.changed, dx: -100)
            swipes.pan(phase, dx: dx)
            XCTAssertEqual(swipes.current?.advance, false)
            swipes.finish(try XCTUnwrap(swipes.releasedID))
        }
        swipes.pan(.changed, dx: -95)
        swipes.pan(.ended, dx: -145)
        XCTAssertNil(swipes.current)
    }
}
