import SwiftData
import XCTest

@testable import TraceLedger

// Both ends of the 0.4.8 relationship must use the old Visit, which has no residentID.
private enum Ledger048 {
    @Model
    final class Bill {
        @Attribute(.unique) var id: UUID
        var occurredAt: Date
        var recordedAt: Date
        var refunded: Int = 0
        var cents: Int
        var product: String
        var kind: String
        var note: String
        var origin: String
        @Relationship(deleteRule: .cascade) var visit: Visit?

        init(time: Date) {
            id = UUID()
            occurredAt = time
            recordedAt = time.addingTimeInterval(15)
            cents = 1_650
            product = "河畔咖啡"
            kind = Category.food.rawValue
            note = "早餐"
            origin = Source.shortcut.rawValue
        }
    }

    @Model
    final class Visit {
        @Attribute(.unique) var id: UUID
        var title: String
        var observedAt: Date
        var longitude: Double?
        var latitude: Double?
        var amapLongitude: Double?
        var amapLatitude: Double?
        var accuracy: Double?
        var origin: String
        var matchedPreset: Bool
        var candidate: Bool
        var reusedName: Bool = false
        @Relationship(inverse: \Bill.visit) var bill: Bill?

        init(_ place: Place, source: Source) {
            id = UUID()
            title = place.name
            observedAt = place.observedAt
            longitude = place.device?.lng
            latitude = place.device?.lat
            amapLongitude = place.amap?.lng
            amapLatitude = place.amap?.lat
            accuracy = place.accuracy
            origin = source.rawValue
            matchedPreset = place.matchedPreset
            candidate = place.candidate
            reusedName = place.reusedName
        }
    }
}

final class ResidentMigrationTests: XCTestCase {
    @MainActor func testUpgradePreservesBillAndVisitsAndPersistsNewResidentID() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func open(_ schema: Schema) throws -> ModelContainer {
            let config = ModelConfiguration(
                schema: schema, url: folder.appending(path: "Ledger.store"), cloudKitDatabase: .none)
            return try ModelContainer(for: schema, configurations: [config])
        }

        let time = Date(timeIntervalSinceReferenceDate: 785_000_000)
        let point = Point(lng: 117.12, lat: 39.12)
        let independent = Place(
            name: "图书馆", observedAt: time.addingTimeInterval(-600), device: point,
            amap: point.forAMap, accuracy: 12, matchedPreset: true)
        let linked = Place(
            name: "河畔咖啡", observedAt: time, device: Point(lng: 117.13, lat: 39.13), candidate: true)
        let billID: UUID
        let visitIDs: [UUID]
        do {
            let old = try open(Schema([Ledger048.Bill.self, Ledger048.Visit.self, PendingReceipt.self]))
            let bill = Ledger048.Bill(time: time)
            let first = Ledger048.Visit(independent, source: .shortcut)
            let second = Ledger048.Visit(linked, source: .expense)
            old.mainContext.insert(bill)
            old.mainContext.insert(first)
            old.mainContext.insert(second)
            bill.visit = second
            try old.mainContext.save()
            billID = bill.id
            visitIDs = [first.id, second.id]
        }

        let current = Schema([Bill.self, Visit.self, PendingReceipt.self])
        let ordered = FetchDescriptor<Visit>(sortBy: [SortDescriptor(\Visit.observedAt)])
        let residentID = UUID()
        let fresh = Place(
            name: "新常驻点", observedAt: time.addingTimeInterval(600), device: point,
            matchedPreset: true, residentID: residentID)
        do {
            let updated = try open(current)
            let context = updated.mainContext
            let bills = try context.fetch(FetchDescriptor<Bill>())
            XCTAssertEqual(bills.map(\.id), [billID])
            let bill = try XCTUnwrap(bills.first)
            XCTAssertEqual(bill.product, "河畔咖啡")
            XCTAssertEqual(bill.cents, 1_650)
            XCTAssertEqual(bill.occurredAt, time)
            XCTAssertEqual(bill.visit?.id, visitIDs.last)
            let visits = try context.fetch(ordered)
            XCTAssertEqual(visits.map(\.id), visitIDs)
            XCTAssertEqual(visits.map(\.place), [independent, linked])
            XCTAssertTrue(visits.allSatisfy { $0.residentID == nil })
            XCTAssertNil(visits.first?.bill)
            XCTAssertEqual(visits.last?.bill?.id, billID)
            try Ledger.addVisit(fresh, source: .shortcut, in: context)
        }

        let reopened = try open(current)
        let visits = try reopened.mainContext.fetch(ordered)
        XCTAssertEqual(visits.map(\.place), [independent, linked, fresh])
        XCTAssertEqual(visits.last?.residentID, residentID)
        XCTAssertEqual(try Ledger.previousIndependent(at: fresh.observedAt, in: reopened.mainContext), fresh)
    }
}
