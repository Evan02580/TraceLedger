import XCTest

@testable import TraceLedger

final class ExportSelectionTests: XCTestCase {
    func testSwitchingFormatsNeverExportsBothSheetsAsCSV() {
        var choice = ExportSelection()
        XCTAssertEqual(choice.format, .excel)
        XCTAssertEqual(choice.scope, .all)
        choice.setFormat(.csv)
        XCTAssertEqual(choice.scope, .bills)
        choice.toggle(.visits)
        XCTAssertEqual(choice.selected, [.visits])
        choice.toggle(.visits)
        XCTAssertEqual(choice.scope, .positions)
        choice.setFormat(.excel)
        XCTAssertEqual(choice.scope, .all)
        choice.toggle(.bills)
        XCTAssertEqual(choice.scope, .positions)
        choice.setFormat(.csv)
        XCTAssertEqual(choice.selected, [.visits])
        choice.setFormat(.excel)
        choice.toggle(.visits)
        XCTAssertNil(choice.scope)
        choice.toggle(.bills)
        XCTAssertEqual(choice.scope, .bills)
    }
}
