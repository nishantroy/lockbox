import Foundation

/// The bounded reporting periods exposed by the Insights surface.
public enum InsightsPeriod: String, CaseIterable, Sendable {
    case today
    case sevenDays

    public var title: String {
        switch self {
        case .today: "Today"
        case .sevenDays: "7 days"
        }
    }
}

/// A value rendered by the report extension. Names are display labels only; no
/// token or identifier is represented by this model.
public struct InsightsUsageItem: Equatable, Sendable {
    public let name: String
    public let duration: TimeInterval

    public init(name: String, duration: TimeInterval) {
        self.name = name
        self.duration = duration
    }
}

/// A time segment returned by DeviceActivityReport. The label is formatted in
/// the report extension from Apple's date interval and is not persisted.
public struct InsightsTimeSegment: Equatable, Sendable {
    public let label: String
    public let duration: TimeInterval

    public init(label: String, duration: TimeInterval) {
        self.label = label
        self.duration = duration
    }
}

/// The small, pure boundary between Apple's report values and presentation.
/// It deliberately contains no tokens, bundle identifiers, persistence or
/// network fields.
public struct InsightsSnapshot: Equatable, Sendable {
    public let totalDuration: TimeInterval
    public let applications: [InsightsUsageItem]
    public let categories: [InsightsUsageItem]
    public let segments: [InsightsTimeSegment]

    public init(
        totalDuration: TimeInterval,
        applications: [InsightsUsageItem] = [],
        categories: [InsightsUsageItem] = [],
        segments: [InsightsTimeSegment] = []
    ) {
        self.totalDuration = max(0, totalDuration)
        self.applications = applications
        self.categories = categories
        self.segments = segments
    }

    public static let empty = InsightsSnapshot(totalDuration: 0)
}

public enum InsightsFormatter {
    /// Compact, deterministic duration text for cards and tests.
    public static func duration(_ interval: TimeInterval) -> String {
        let totalMinutes = max(0, Int(interval.rounded() / 60))
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        switch (hours, minutes) {
        case (0, 0): return "0 min"
        case (0, let minutes): return "\(minutes) min"
        case (let hours, 0): return hours == 1 ? "1 hr" : "\(hours) hrs"
        case (let hours, let minutes):
            let hourText = hours == 1 ? "1 hr" : "\(hours) hrs"
            return "\(hourText) \(minutes) min"
        }
    }

    public static func sorted(_ items: [InsightsUsageItem]) -> [InsightsUsageItem] {
        items.sorted {
            if $0.duration == $1.duration { return $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            return $0.duration > $1.duration
        }
    }
}

public enum InsightsReportState: Equatable, Sendable {
    case loading
    case unavailable(String)
    case available(InsightsSnapshot)
}

public enum InsightsReportContext {
    public static let today = "com.phone-lockbox.insights.today"
    public static let sevenDays = "com.phone-lockbox.insights.seven-days"
}
