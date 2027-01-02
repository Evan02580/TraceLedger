import Observation
import UIKit
import XCTest

@testable import TraceLedger

@MainActor
final class DatePageSwipeTests: XCTestCase {
    private let older = Date(timeIntervalSinceReferenceDate: 10)
    private let newer = Date(timeIntervalSinceReferenceDate: 20)

    func testDragMovesPagesWithoutInvalidatingHeaderOrPageContent() {
        let swipes = DatePageSwipes()
        swipes.pan(.began, dx: -1)
        let offsetChanged = expectation(description: "The offset tracks the drag")
        withObservationTracking {
            XCTAssertEqual(swipes.current?.translation, -1)
        } onChange: {
            offsetChanged.fulfill()
        }
        withObservationTracking {
            XCTAssertNotNil(swipes.current)
            XCTAssertEqual(swipes.current?.target(previous: older, next: newer), newer)
            XCTAssertNil(swipes.releasedID)
        } onChange: {
            XCTFail("A drag sample invalidated the page or header")
        }
        for distance in Array(2...300) + (1...299).reversed() {
            let dx = -CGFloat(distance)
            swipes.pan(.changed, dx: dx)
            XCTAssertEqual(swipes.current?.translation, dx)
        }
        wait(for: [offsetChanged], timeout: 1)
    }

    func testQueueingAnotherSwipeLeavesTheLandingPagesAlone() {
        let swipes = DatePageSwipes()
        swipes.pan(.began, dx: -90)
        swipes.pan(.ended, dx: -90)
        withObservationTracking {
            XCTAssertEqual(swipes.current?.target(previous: older, next: newer), newer)
            XCTAssertNotNil(swipes.releasedID)
            XCTAssertEqual(swipes.current?.translation, -90)
        } onChange: {
            XCTFail("A queued gesture interrupted the landing page")
        }
        swipes.pan(.began, dx: 1)
        swipes.pan(.changed, dx: 115)
        swipes.pan(.ended, dx: 125)
    }

    func testFastSwipesUseNeighborsOfThePageThatJustLanded() throws {
        let swipes = DatePageSwipes()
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
        let swipes = DatePageSwipes()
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
        let swipes = DatePageSwipes()
        swipes.pan(.began, dx: -10)
        swipes.pan(.changed, dx: -120)
        let targetChanged = expectation(description: "Crossing zero updates the preview")
        withObservationTracking {
            XCTAssertEqual(swipes.current?.target(previous: older, next: newer), newer)
        } onChange: {
            targetChanged.fulfill()
        }
        swipes.pan(.changed, dx: 0)
        wait(for: [targetChanged], timeout: 1)
        XCTAssertNil(swipes.current?.target(previous: older, next: newer))
        swipes.pan(.changed, dx: 55)
        XCTAssertEqual(swipes.current?.translation, 55)
        XCTAssertEqual(swipes.current?.target(previous: older, next: newer), older)
        swipes.pan(.ended, dx: 60)
        XCTAssertEqual(swipes.current?.advance, true)
    }

    func testCancelledAndInterruptedGesturesDoNotTurnPages() throws {
        let swipes = DatePageSwipes()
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
