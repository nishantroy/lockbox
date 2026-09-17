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
}
