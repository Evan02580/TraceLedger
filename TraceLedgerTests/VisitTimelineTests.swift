import Foundation
import SwiftData
import XCTest

@testable import TraceLedger

final class VisitTimelineTests: XCTestCase {
    @MainActor func testEditingVisitTimeMovesTheSamePinToTheSelectedDay() throws {
        let state = AppState()
        try XCTSkipUnless(state.isolated)
        let container = try XCTUnwrap(state.container)
        let context = container.mainContext
        let midnight = Calendar.current.startOfDay(for: .now)
        let earlier = midnight.addingTimeInterval(-60)
        state.day = earlier
        let point = Point(lng: 117.15, lat: 39.1)
        var place = Place(name: "湖边", observedAt: earlier, device: point, accuracy: 12, reusedName: true)
        try Ledger.addVisit(place, source: .automatic, in: context)
        let visit = try XCTUnwrap(context.fetch(History.visits(on: earlier)).first)
        let gate = Place(name: "北门", observedAt: midnight, device: Point(lng: 117.25, lat: 39.1))
        try Ledger.addVisit(gate, source: .manual, in: context)

        place.observedAt = midnight.addingTimeInterval(60)
        try state.updateVisit(visit, title: place.name, observedAt: place.observedAt)

        let saved = ModelContext(container)
        XCTAssertEqual(state.day, place.observedAt)
        XCTAssertEqual(try saved.fetchCount(History.visits(on: earlier)), 0)
        let timeline = VisitTimeline(try saved.fetch(History.visits(on: state.day)))
        XCTAssertEqual(timeline.visits.map(\.place), [place, gate])
        XCTAssertEqual(timeline.numbers[visit.id], 2)
        XCTAssertEqual(timeline.pins.last?.label, "00:01 湖边")
    }

    @MainActor func testTextOnlyVisitKeepsItsOwnTimeWhenEditingTheBillLater() throws {
        let state = AppState()
        try XCTSkipUnless(state.isolated)
        let context = try XCTUnwrap(state.container?.mainContext)
        let purchase = Date.now
        let place = Place(name: "店内", observedAt: purchase)
        let bill = try Ledger.save(.init(product: "茶", amount: "12", time: purchase, place: place), in: context)
        let visit = try XCTUnwrap(bill.visit)
        let id = visit.id
        let changed = purchase.addingDays(-1)
        XCTAssertThrowsError(try state.updateVisit(visit, title: "  ", observedAt: changed))
        XCTAssertEqual(visit.observedAt, purchase)
        try state.updateVisit(visit, title: "北门", observedAt: changed)
        XCTAssertEqual(bill.occurredAt, purchase)
        XCTAssertFalse(DayEvent.together(bill, visit))
        var edit = bill.draft
        edit.time = purchase.addingTimeInterval(120)
        try Ledger.save(edit, editing: bill, in: context)
        XCTAssertEqual(bill.visit?.id, id)
        XCTAssertEqual(bill.visit?.title, "北门")
        XCTAssertEqual(bill.visit?.observedAt, changed)
    }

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
