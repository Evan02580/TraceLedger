#if VERIFY_LARGE_LEDGER
import SwiftData
import XCTest

@testable import TraceLedger

/// An opt-in, on-disk import of several months of generated records. Uses a separate temporary store.
final class VolumeTests: XCTestCase {
    @MainActor func testImportAndReopenHistory() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let schema = Schema([Bill.self, Visit.self])
        let config = ModelConfiguration(
            schema: schema, url: dir.appendingPathComponent("volume.store"), cloudKitDatabase: .none)
        var begin = Date()
        func split(_ name: String) {
            print("Volume \(name) \(Date().timeIntervalSince(begin)) s")
            begin = Date()
        }
        let tables = try await Task.detached {
            var rows = "time,lng,lat,poi\n"
            for i in 0..<20000 {
                rows += "\(1_700_000_000 + 900*i),117.19,39.11,地点 \(i % 80)\n"
            }
            var purchases = "time,type,amount,object\n"
            for i in 0..<3000 {
                purchases += "\(1_700_000_000 + 6000*i),餐饮,23.50,小店 \(i)\n"
            }
            return try [rows, purchases].flatMap { try TableFile.tables(data: Data($0.utf8), fileExtension: "csv") }
        }.value
        split("csv")
        var ticks = 0
        let probe = Task { @MainActor in
            while !Task.isCancelled {
                try await Task.sleep(for: .milliseconds(40))
                ticks += 1
            }
        }
        defer { probe.cancel() }
        do {
            let container = try ModelContainer(for: schema, configurations: [config])
            let plan = try await ImportPlan.prepare(tables, coordinates: .gps, in: container)
            XCTAssertEqual(plan.issues.count, 0)
            XCTAssertEqual(plan.count, 23000)
            split("preview")
            let before = ticks
            try await plan.write(in: container)
            split("commit")
            print("Volume main actor responded \(ticks - before) times during import")
            XCTAssertGreaterThan(ticks, before)
            XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<Visit>()), 20000)
        }
        let reopened = try ModelContainer(for: schema, configurations: [config])
        let context = reopened.mainContext
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Bill>()), 3000)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Visit>()), 20000)
        split("reopen")
        let day = Date(timeIntervalSince1970: 1_703_010_000)
        let visits = try context.fetch(History.visits(on: day))
        XCTAssertEqual(visits.count, 96)
        split("day")
        let bills = try context.fetch(
            FetchDescriptor<Bill>(sortBy: [SortDescriptor(\.occurredAt, order: .reverse)]))
        let search = BillSearch("小店 2059")
        let result = bills.filter { search.matches($0) }
        XCTAssertEqual(result.count, 1)
        split("find")
        let duplicate = try await ImportPlan.prepare(tables, coordinates: .gps, in: reopened)
        XCTAssertEqual(duplicate.duplicates, 23000)
        XCTAssertEqual(duplicate.count, 0)
        split("recheck")
    }
}
#endif
