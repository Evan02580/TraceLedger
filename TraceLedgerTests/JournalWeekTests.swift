import Foundation
import XCTest

@testable import TraceLedger

final class JournalWeekTests: XCTestCase {
    @MainActor func testBrowseAcrossYearWithoutChangingSelectionAndReturnOnDaySwipe() throws {
        let app = AppState()
        let selected = try XCTUnwrap(ImportDate().parse("2027/01/03 12:34"))
        app.day = selected
        let slide = JournalSlide()
        slide.width = 344
        func finish(_ step: Int) {
            slide.move(.finish(step: step), from: app.day, state: app, reduceMotion: true)
        }
        finish(-7)
        XCTAssertEqual(app.day, selected)
        XCTAssertEqual(app.journalWeekStart.label("yyyy-MM-dd HH:mm"), "2026-12-21 00:00")
        finish(-7)
        finish(7)
        XCTAssertEqual(app.day, selected)
        XCTAssertEqual(app.journalWeekStart.label("yyyy-MM-dd"), "2026-12-21")
        finish(1)
        XCTAssertEqual(app.day, selected.addingDays(1))
        XCTAssertEqual(app.journalWeekStart.label("yyyy-MM-dd"), "2027-01-04")
        XCTAssertEqual(app.journalWeekOffset, 0)
        finish(-7)
        app.day = selected
        XCTAssertEqual(app.journalWeekStart.label("yyyy-MM-dd"), "2026-12-28")
        XCTAssertEqual(app.journalWeekOffset, 0)
    }

    @MainActor func testInterruptedWeekDragNeverChangesDateOrTotals() {
        let app = AppState()
        let selection = app.day
        let slide = JournalSlide()
        slide.width = 344
        slide.move(.moving(step: 7, translation: -120), from: selection, state: app, reduceMotion: false)
        XCTAssertTrue(slide.browsingWeek)
        XCTAssertEqual(slide.translation, -120)
        XCTAssertEqual(slide.amountOpacity, 1)
        slide.reset()
        XCTAssertEqual(app.day, selection)
        XCTAssertEqual(app.journalWeekOffset, 0)
        XCTAssertEqual(slide.translation, 0)
        XCTAssertFalse(slide.browsingWeek)
    }
}
