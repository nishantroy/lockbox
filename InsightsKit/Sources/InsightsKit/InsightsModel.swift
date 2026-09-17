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

public struct InsightsFilterWindow: Equatable, Sendable {
    public let interval: DateInterval
    public let segment: InsightsSegmentInterval

    public init(interval: DateInterval, segment: InsightsSegmentInterval) {
        self.interval = interval
        self.segment = segment
    }
}

public enum InsightsSegmentInterval: Equatable, Sendable {
    case hourly
    case daily
}

/// Builds report boundaries from civil calendar dates rather than elapsed-hour
/// arithmetic. Callers provide the clock and calendar so DST and timezone
/// behavior can be tested without depending on the device clock.
public enum InsightsFilterWindowBuilder {
    public static func window(
        for period: InsightsPeriod,
        now: Date,
        calendar: Calendar
    ) -> InsightsFilterWindow {
        let startOfToday = calendar.startOfDay(for: now)
        let start: Date
        let segment: InsightsSegmentInterval
        switch period {
        case .today:
            start = startOfToday
            segment = .hourly
        case .sevenDays:
            start = calendar.date(byAdding: .day, value: -6, to: startOfToday) ?? startOfToday
            segment = .daily
        }
        return InsightsFilterWindow(
            interval: DateInterval(start: start, end: max(start, now)),
            segment: segment
        )
    }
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

    /// Keeps distinct transient report rows distinguishable when Apple gives
    /// two items the same localized display name. The suffix is presentation
    /// text only; no token or identifier enters the model.
    public static func disambiguated(_ items: [InsightsUsageItem]) -> [InsightsUsageItem] {
        let counts = Dictionary(grouping: items.indices, by: { items[$0].name })
            .mapValues(\.count)
        var occurrences: [String: Int] = [:]
        return items.map { item in
            guard counts[item.name, default: 0] > 1 else { return item }
            let occurrence = occurrences[item.name, default: 0] + 1
            occurrences[item.name] = occurrence
            return InsightsUsageItem(name: "\(item.name) (\(occurrence))", duration: item.duration)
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
