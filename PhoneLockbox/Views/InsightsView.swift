import DeviceActivity
import FamilyControls
import InsightsKit
import SwiftUI

struct InsightsView: View {
    @State private var period: InsightsPeriod = .today
    @State private var authorizationStatus: AuthorizationStatus = .notDetermined
    @State private var isRefreshingAuthorization = true
    @State private var reportRevision = 0
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        LockboxScrollView {
            LockboxPageHeader(title: "Insights")
            Text("A private view of the Screen Time data Apple makes available to this report.")
                .font(.subheadline)
                .foregroundStyle(LockboxTheme.secondary)

            Picker("Period", selection: $period) {
                ForEach(InsightsPeriod.allCases, id: \.self) { value in
                    Text(value.title).tag(value)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityLabel("Insights period")

            if isRefreshingAuthorization {
                loadingCard
            } else if hasReportAuthorization {
                DeviceActivityReport(
                    DeviceActivityReport.Context(reportContext),
                    filter: reportFilter
                )
                .id(reportRevision)
                .frame(minHeight: 380)
                .clipShape(RoundedRectangle(cornerRadius: LockboxTheme.cornerRadius, style: .continuous))
                .accessibilityElement(children: .contain)
            } else {
                unavailableCard
            }

            LockboxCard {
                Label("What this shows", systemImage: "lock.shield")
                    .font(.headline)
                Text("Only values Apple provides inside the report extension are rendered. Phone Lockbox does not save or export usage data, app identifiers, tokens, pickups or notifications.")
                    .font(.footnote)
                    .foregroundStyle(LockboxTheme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }
        }
        .task { refreshAuthorization() }
        .onChange(of: period) { _, _ in refreshReport() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshReport() }
        }
        .onReceive(NotificationCenter.default.publisher(for: Self.calendarDayChanged)) { _ in
            refreshReport()
        }
        .onReceive(NotificationCenter.default.publisher(for: Self.timeZoneChanged)) { _ in
            refreshReport()
        }
        .onReceive(NotificationCenter.default.publisher(for: Self.calendarChanged)) { _ in
            refreshReport()
        }
    }

    private static let calendarDayChanged = Notification.Name("NSCalendarDayChangedNotification")
    private static let timeZoneChanged = Notification.Name("NSSystemTimeZoneDidChangeNotification")
    private static let calendarChanged = Notification.Name("NSCurrentLocaleDidChangeNotification")

    private var hasReportAuthorization: Bool {
        if #available(iOS 26.4, *), authorizationStatus == .approvedWithDataAccess {
            return true
        }
        return authorizationStatus == .approved
    }

    private var reportContext: String {
        switch period {
        case .today: InsightsReportContext.today
        case .sevenDays: InsightsReportContext.sevenDays
        }
    }

    private var reportFilter: DeviceActivityFilter {
        var calendar = Calendar.autoupdatingCurrent
        calendar.locale = .autoupdatingCurrent
        calendar.timeZone = .autoupdatingCurrent
        let window = InsightsFilterWindowBuilder.window(for: period, now: Date(), calendar: calendar)
        let segment: DeviceActivityFilter.SegmentInterval
        switch window.segment {
        case .hourly:
            segment = .hourly(during: window.interval)
        case .daily:
            segment = .daily(during: window.interval)
        }
        return DeviceActivityFilter(segment: segment, devices: .all)
    }

    private var loadingCard: some View {
        LockboxCard {
            ProgressView("Checking Screen Time access…")
                .tint(LockboxTheme.accent)
                .foregroundStyle(LockboxTheme.secondary)
                .accessibilityLabel("Checking Screen Time access")
        }
    }

    @ViewBuilder
    private var unavailableCard: some View {
        LockboxCard {
            switch authorizationStatus {
            case .notDetermined:
                Label("Screen Time access is not set up", systemImage: "questionmark.circle")
                    .font(.headline)
                Text("Insights stays unavailable until Screen Time access is approved in Settings. This surface does not request access or change your Lockbox rules.")
                    .font(.footnote)
                    .foregroundStyle(LockboxTheme.secondary)
                    .padding(.top, 6)
            case .denied:
                Label("Insights unavailable", systemImage: "hand.raised")
                    .font(.headline)
                Text("Screen Time access is denied. Re-enable it in Settings if you want Apple’s report data here.")
                    .font(.footnote)
                    .foregroundStyle(LockboxTheme.secondary)
                    .padding(.top, 6)
            case .approved:
                Label("Insights unavailable", systemImage: "exclamationmark.triangle")
                    .font(.headline)
                Text("Apple has not made Screen Time report data available on this device.")
                    .font(.footnote)
                    .foregroundStyle(LockboxTheme.secondary)
                    .padding(.top, 6)
            @unknown default:
                Label("Insights unavailable", systemImage: "exclamationmark.triangle")
                    .font(.headline)
                Text("Apple has not made Screen Time report data available on this device.")
                    .font(.footnote)
                    .foregroundStyle(LockboxTheme.secondary)
                    .padding(.top, 6)
            }
        }
    }

    private func refreshAuthorization() {
        isRefreshingAuthorization = true
        authorizationStatus = AuthorizationCenter.shared.authorizationStatus
        isRefreshingAuthorization = false
    }

    private func refreshReport() {
        refreshAuthorization()
        reportRevision &+= 1
    }
}

private struct InsightsPreviewCard: View {
    let snapshot: InsightsSnapshot

    var body: some View {
        LockboxCard {
            Text(InsightsFormatter.duration(snapshot.totalDuration))
                .font(.title.weight(.semibold))
            Text("Static preview — no Screen Time data is present in the simulator.")
                .font(.footnote)
                .foregroundStyle(LockboxTheme.secondary)
            ForEach(InsightsFormatter.sorted(snapshot.applications), id: \.name) { item in
                LockboxValueRow(label: item.name, value: InsightsFormatter.duration(item.duration))
            }
        }
    }
}

#Preview("Insights preview") {
    NavigationStack {
        LockboxScrollView {
            LockboxPageHeader(title: "Insights")
            InsightsPreviewCard(snapshot: InsightsSnapshot(
                totalDuration: 2 * 60 * 60 + 14 * 60,
                applications: [
                    InsightsUsageItem(name: "Reading", duration: 62 * 60),
                    InsightsUsageItem(name: "Messages", duration: 31 * 60)
                ]
            ))
        }
    }
    .lockboxScreen()
}
