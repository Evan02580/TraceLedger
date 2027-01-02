import Foundation
import Observation
import XCTest

@testable import TraceLedger

final class JournalWeekTests: XCTestCase {
    @MainActor func testContinuousPansOnlyInvalidateTheirOffsets() {
        let app = AppState()
        for step in [-1, 1, -7, 7] {
            let slide = JournalSlide()
            slide.resize(to: 360)
            let direction: CGFloat = step > 0 ? -1 : 1
            slide.move(.moving(step: step, translation: direction), from: app.day, state: app, reduceMotion: false)
            withObservationTracking {
                XCTAssertEqual(slide.step, step)
                XCTAssertEqual(slide.dayStep, abs(step) == 7 ? 0 : step)
                XCTAssertFalse(slide.settling)
                XCTAssertEqual(slide.width, 360)
                XCTAssertEqual(slide.amountOpacity, 1)
            } onChange: {
                XCTFail("Dragging in one direction rebuilt the list or week")
            }
            for i in 2...300 {
                let dx = CGFloat(i) * direction
                slide.move(.moving(step: step, translation: dx), from: app.day, state: app, reduceMotion: false)
                XCTAssertEqual(slide.translation, dx)
            }
        }
    }

    @MainActor func testSuccessivePansFinishPreviousSelectionExactlyOnce() throws {
        let app = AppState()
        let start = try XCTUnwrap(ImportDate().parse("2027/01/01 08:00"))
        app.day = start
        let slide = JournalSlide()
        slide.resize(to: 360)
        func swipe(_ step: Int, cancelled: Bool = false) {
            slide.finishLanding(in: app, interrupted: true)
            slide.move(
                .moving(step: step, translation: step > 0 ? -160 : 160),
                from: app.day, state: app, reduceMotion: false)
            slide.move(.finish(step: cancelled ? 0 : step), from: app.day, state: app, reduceMotion: false)
        }
        swipe(-1)
        swipe(-1)
        swipe(1)
        swipe(1, cancelled: true)
        swipe(7)
        slide.finishLanding(in: app, interrupted: true)
        slide.finishLanding(in: app)
        XCTAssertEqual(app.day, start.addingDays(-1))
        XCTAssertEqual(app.journalWeekOffset, 1)
        XCTAssertEqual(slide.amountOpacity, 1)
        XCTAssertEqual(slide.translation, 0)
        XCTAssertFalse(slide.settling)
    }

    @MainActor func testForegroundingOnSameDayPreservesWeekAndDayIdentity() {
        let app = AppState()
        let today = app.day
        app.journalWeekOffset = -2
        app.dayChanged(now: Calendar.current.startOfDay(for: today))
        XCTAssertEqual(app.journalWeekOffset, -2)
        XCTAssertEqual(app.day, today)
        app.dayChanged(now: today.addingDays(1))
        XCTAssertEqual(app.journalWeekOffset, 0)
        XCTAssertEqual(app.day, today.addingDays(1))
        app.day = today.addingDays(-10)
        app.dayChanged(now: today.addingDays(2))
        XCTAssertEqual(app.day, today.addingDays(-10))
    }

    @MainActor func testRepeatedDeleteDragsDoNotInvalidateOtherRows() {
        let reveal = RowReveal()
        let active = UUID()
        let other = UUID()
        reveal.begin(active, dx: -4)
        withObservationTracking {
            XCTAssertEqual(reveal.width(for: other), 0)
        } onChange: {
            XCTFail("An inactive row observed the drag distance")
        }
        for _ in 0..<5 {
            for dx in stride(from: -110, through: 10, by: 2) {
                reveal.move(CGFloat(dx))
                XCTAssertEqual(reveal.width(for: active), CGFloat(max(0, -dx)))
            }
        }
    }

    @MainActor func testDeleteDragResumesOnlyOnTheSameRow() {
        let reveal = RowReveal()
        let first = UUID()
        let second = UUID()
        reveal.begin(first, dx: -2)
        reveal.settle(-45)
        XCTAssertEqual(reveal.width(for: first), RowReveal.distance)
        reveal.begin(first, dx: -10)
        XCTAssertEqual(reveal.width(for: first), RowReveal.distance + 10)
        reveal.begin(second, dx: -10)
        XCTAssertEqual(reveal.width(for: first), 0)
        XCTAssertEqual(reveal.width(for: second), 10)
        reveal.settle(-RowReveal.distance / 2)
        XCTAssertNil(reveal.id)
        XCTAssertEqual(reveal.width(for: second), 0)
    }

    func testHeadingTakesPriorityOverWeekScrolledUnderIt() {
        let bounds: [JournalTarget: CGRect] = [
            .heading: CGRect(x: 0, y: 0, width: 390, height: 56),
            .week: CGRect(x: 18, y: 10, width: 354, height: 64),
        ]
        let heading = JournalTarget.hit(CGPoint(x: 330, y: 28), bounds: bounds)
        XCTAssertEqual(heading, .heading)
        XCTAssertEqual(heading.dayOffset(for: -100), 7)
        let week = JournalTarget.hit(CGPoint(x: 330, y: 68), bounds: bounds)
        XCTAssertEqual(week, .week)
        XCTAssertEqual(week.dayOffset(for: 100), -7)
    }

    func testEntireListPagesInBothDirections() {
        let bounds: [JournalTarget: CGRect] = [
            .heading: CGRect(x: 0, y: 0, width: 390, height: 56),
            .week: CGRect(x: 18, y: 56, width: 354, height: 64),
        ]
        for x: CGFloat in [18, 195, 254, 370] {
            let target = JournalTarget.hit(CGPoint(x: x, y: 250), bounds: bounds)
            XCTAssertEqual(target, .day)
            XCTAssertEqual(target.dayOffset(for: -160), 1)
            XCTAssertEqual(target.dayOffset(for: 0), 0)
            XCTAssertEqual(target.dayOffset(for: 90), -1)
        }
    }

    @MainActor func testDayProgressFollowsTheDragWithoutCommittingASelection() throws {
        let app = AppState()
        let sunday = try XCTUnwrap(ImportDate().parse("2027/01/03 12:34"))
        app.day = sunday
        let slide = JournalSlide()
        slide.resize(to: 360)
        func drag(_ dx: CGFloat) {
            let step = JournalTarget.day.dayOffset(for: dx)
            slide.move(.moving(step: step, translation: dx), from: sunday, state: app, reduceMotion: false)
        }
        drag(-180)
        slide.resize(to: CGFloat(360).nextUp)
        XCTAssertEqual(slide.dayStep, 1)
        XCTAssertEqual(slide.dayProgress, 0.5)
        drag(-90)
        XCTAssertEqual(slide.dayProgress, 0.25)
        drag(450)
        XCTAssertEqual(slide.dayStep, -1)
        XCTAssertEqual(slide.dayProgress, 1)
        drag(0)
        XCTAssertEqual(slide.dayStep, 0)
        XCTAssertEqual(slide.dayProgress, 0)
        XCTAssertEqual(app.day, sunday)
    }

    @MainActor func testBrowseAcrossYearWithoutChangingSelectionAndReturnOnDaySwipe() throws {
        let app = AppState()
        let selected = try XCTUnwrap(ImportDate().parse("2027/01/03 12:34"))
        app.day = selected
        let slide = JournalSlide()
        slide.resize(to: 344)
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
        slide.resize(to: 344)
        slide.move(.moving(step: 7, translation: -120), from: selection, state: app, reduceMotion: false)
        XCTAssertTrue(slide.browsingWeek)
        XCTAssertEqual(slide.dayStep, 0)
        XCTAssertEqual(slide.dayProgress, 0)
        XCTAssertEqual(slide.translation, -120)
        XCTAssertEqual(slide.amountOpacity, 1)
        slide.resize(to: 640)
        XCTAssertEqual(app.day, selection)
        XCTAssertEqual(app.journalWeekOffset, 0)
        XCTAssertEqual(slide.translation, 0)
        XCTAssertFalse(slide.browsingWeek)
    }
}
