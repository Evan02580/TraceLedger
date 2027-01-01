import Foundation
import XCTest

@testable import TraceLedger

final class VisitTimelineTests: XCTestCase {
    @MainActor func testChronologicalNumbersOmitMissingPointsAndKeepRepeatVisits() {
        let start = Date()
        let point = Point(lng: 117.15, lat: 39.1)
        func sample(_ seconds: TimeInterval, _ location: Point?) -> Visit {
            Visit(
                Place(name: "湖边", observedAt: start.addingTimeInterval(seconds), device: location), source: .manual)
        }
        let first = sample(0, point)
        let missing = sample(5, nil)
        let invalid = sample(10, Point(lng: 190, lat: 40))
        let middle = sample(15, Point(lng: 117.25, lat: 39.1))
        let last = sample(20, point)
        let timeline = VisitTimeline([last, invalid, middle, first, missing])
        XCTAssertEqual(timeline.visits.map(\.id), [last, middle, invalid, missing, first].map(\.id))
        XCTAssertEqual(timeline.pins.map(\.id), [first, middle, last].map(\.id))
        XCTAssertEqual(timeline.numbers, [first.id: 1, middle.id: 2, last.id: 3])
        XCTAssertEqual(timeline.pins.compactMap(\.number), [1, 2, 3])
        XCTAssertEqual(VisitTimeline([first, last]).numbers[last.id], 2)
        middle.observedAt = first.observedAt
        XCTAssertEqual(VisitTimeline([middle, first]).numbers, VisitTimeline([first, middle]).numbers)
    }
}
