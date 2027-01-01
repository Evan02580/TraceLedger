import Foundation
import SwiftData
import XCTest

@testable import TraceLedger

@MainActor
final class RecordUndoTests: XCTestCase {
    private func seed(in context: ModelContext) throws -> Bill {
        let time = Date(timeIntervalSince1970: 1_800_000_000)
        let place = Place(
            name: "北门店", observedAt: time.addingTimeInterval(120),
            device: Point(lng: 117.17, lat: 39.12), amap: Point(lng: 117.18, lat: 39.13), accuracy: 18,
            matchedPreset: true, candidate: true)
        let draft = Draft(
            product: "便当", category: .food, amount: "23.45", time: time, note: "含餐盒",
            source: .shortcut, place: place, refund: "3.45")
        let bill = try Ledger.stage(draft, recordedAt: time.addingTimeInterval(400), in: context)
        try Ledger.commit(context)
        return bill
    }

    func testImmediateCascadeAndExactRestoration() throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let bill = try seed(in: context)
        let id = bill.id
        let recordedAt = bill.recordedAt
        let visitID = try XCTUnwrap(bill.visit?.id)
        let draft = bill.draft
        let undo = RecordUndo()
        try undo.delete(bill, in: context)
        XCTAssertEqual(undo.message, "账单已删除")
        let reader = ModelContext(box)
        XCTAssertEqual(try reader.fetchCount(FetchDescriptor<Bill>()), 0)
        XCTAssertEqual(try reader.fetchCount(FetchDescriptor<Visit>()), 0)
        try undo.undo(in: context)
        XCTAssertNil(undo.message)
        let restored = try XCTUnwrap(reader.fetch(FetchDescriptor<Bill>()).first)
        XCTAssertEqual(restored.id, id)
        XCTAssertEqual(restored.recordedAt, recordedAt)
        XCTAssertEqual(restored.draft, draft)
        XCTAssertEqual(restored.visit?.id, visitID)
        XCTAssertEqual(restored.visit?.bill?.id, id)
        XCTAssertThrowsError(try undo.undo(in: context))
    }

    func testLinkedVisitThenBillCanBeUndoneInReverseOrder() throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let bill = try seed(in: context)
        let expected = bill.draft
        let undo = RecordUndo()
        try undo.delete(XCTUnwrap(bill.visit), in: context)
        XCTAssertNil(bill.visit)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Bill>()), 1)
        try undo.delete(bill, in: context)
        try undo.undo(in: context)
        XCTAssertEqual(undo.message, "位置记录已删除")
        let restored = try XCTUnwrap(context.fetch(FetchDescriptor<Bill>()).first)
        XCTAssertNil(restored.visit)
        try undo.undo(in: context)
        XCTAssertEqual(restored.draft, expected)
        XCTAssertNil(undo.message)
    }

    func testEachDeletionGetsExactlyFiveSeconds() throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        var time = ContinuousClock.now
        let undo = RecordUndo(now: { time })
        let bill = try seed(in: context)
        let sample = Place(
            name: "上次地点", observedAt: .now, device: Point(lng: 117, lat: 39), accuracy: 24, reusedName: true)
        let visit = Visit(sample, source: .automatic)
        let visitID = visit.id
        context.insert(visit)
        try Ledger.commit(context)
        try undo.delete(bill, in: context)
        time += .seconds(2)
        try undo.delete(visit, in: context)
        time += .seconds(3)
        try undo.undo(in: context)
        let restored = try XCTUnwrap(context.fetch(FetchDescriptor<Visit>()).first)
        XCTAssertEqual(restored.id, visitID)
        XCTAssertEqual(restored.place, sample)
        XCTAssertEqual(restored.origin, Source.automatic.rawValue)
        XCTAssertNil(undo.message)
        XCTAssertThrowsError(try undo.undo(in: context))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Bill>()), 0)
        try undo.delete(restored, in: context)
        time += .milliseconds(4999)
        XCTAssertNotNil(undo.message)
        time += .milliseconds(1)
        XCTAssertNil(undo.message)
        XCTAssertThrowsError(try undo.undo(in: context))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Visit>()), 0)
    }

    func testVisitDoesNotReplaceNewLocationOrResurrectMissingBill() throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let undo = RecordUndo()
        let bill = try seed(in: context)
        try undo.delete(XCTUnwrap(bill.visit), in: context)
        var edited = bill.draft
        edited.place = Place(name: "新地点", observedAt: bill.occurredAt)
        try Ledger.save(edited, editing: bill, in: context)
        XCTAssertThrowsError(try undo.undo(in: context))
        XCTAssertEqual(bill.visit?.title, "新地点")
        try undo.delete(XCTUnwrap(bill.visit), in: context)
        context.delete(bill)
        try Ledger.commit(context)
        XCTAssertThrowsError(try undo.undo(in: context))
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Visit>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Bill>()), 0)
    }

    func testConflictingIDAndUnsavedChangesAreNotOverwritten() throws {
        let box = try Ledger.container(memory: true)
        let context = box.mainContext
        let undo = RecordUndo()
        let bill = try seed(in: context)
        let id = bill.id
        bill.note = "暂未保存"
        XCTAssertThrowsError(try undo.delete(bill, in: context))
        XCTAssertEqual(bill.note, "暂未保存")
        XCTAssertNil(undo.message)
        try Ledger.commit(context)
        try undo.delete(bill, in: context)
        let imported = try Ledger.stage(Draft(product: "回导账单", amount: "28"), importedID: id, in: context)
        XCTAssertThrowsError(try undo.undo(in: context))
        XCTAssertNotNil(undo.message)
        try Ledger.commit(context)
        XCTAssertThrowsError(try undo.undo(in: context))
        XCTAssertNil(undo.message)
        XCTAssertEqual(imported.product, "回导账单")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Visit>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Bill>()), 1)
    }
}
