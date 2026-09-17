import XCTest
@testable import InsightsKit

final class InsightsModelTests: XCTestCase {
    func testDurationFormattingIsCompactAndDeterministic() {
        XCTAssertEqual(InsightsFormatter.duration(0), "0 min")
        XCTAssertEqual(InsightsFormatter.duration(65 * 60 + 12), "1 hr 5 min")
        XCTAssertEqual(InsightsFormatter.duration(2 * 60 * 60), "2 hrs")
    }

    func testSortingDoesNotExposeOrRequireIdentifiers() {
        let sorted = InsightsFormatter.sorted([
            InsightsUsageItem(name: "Mail", duration: 60),
            InsightsUsageItem(name: "Focus", duration: 180)
        ])
        XCTAssertEqual(sorted.map(\.name), ["Focus", "Mail"])
    }

    func testSnapshotClampsNegativeTotal() {
        XCTAssertEqual(InsightsSnapshot(totalDuration: -1).totalDuration, 0)
    }

    func testTodayWindowUsesLocalCivilMidnight() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-01T05:30:00Z"))
        let window = InsightsFilterWindowBuilder.window(for: .today, now: now, calendar: calendar)

        XCTAssertEqual(window.interval.start, try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-01T04:00:00Z")))
        XCTAssertEqual(window.interval.duration, 90 * 60, accuracy: 0.001)
        XCTAssertEqual(window.segment, .hourly)
    }

    func testMidnightStartsANewCivilTodayWindow() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let midnight = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-06-15T00:00:00Z"))
        let window = InsightsFilterWindowBuilder.window(for: .today, now: midnight, calendar: calendar)

        XCTAssertEqual(window.interval.start, midnight)
        XCTAssertEqual(window.interval.duration, 0, accuracy: 0.001)
    }

    func testSevenDayWindowUsesCivilDaysAcrossSpringDST() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-03-09T18:00:00Z"))
        let window = InsightsFilterWindowBuilder.window(for: .sevenDays, now: now, calendar: calendar)

        XCTAssertEqual(window.interval.start, try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-03-03T08:00:00Z")))
        XCTAssertEqual(window.segment, .daily)
        XCTAssertEqual(window.interval.duration, 6 * 24 * 60 * 60 + 10 * 60 * 60, accuracy: 0.001)
    }

    func testTimezoneChangesProduceDifferentCivilBoundaries() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-06-15T12:00:00Z"))
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        var tokyo = utc
        tokyo.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))

        let utcWindow = InsightsFilterWindowBuilder.window(for: .today, now: now, calendar: utc)
        let tokyoWindow = InsightsFilterWindowBuilder.window(for: .today, now: now, calendar: tokyo)
        XCTAssertNotEqual(utcWindow.interval.start, tokyoWindow.interval.start)
    }

    func testDuplicateDisplayNamesAreExplicitlyLabeled() {
        let items = InsightsFormatter.disambiguated([
            InsightsUsageItem(name: "Mail", duration: 180),
            InsightsUsageItem(name: "Mail", duration: 60),
            InsightsUsageItem(name: "Focus", duration: 30)
        ])
        XCTAssertEqual(items.map(\.name), ["Mail (1)", "Mail (2)", "Focus"])
    }
}
