import DeviceActivity
import InsightsKit
import ManagedSettings
import SwiftUI

@main
struct PhoneLockboxInsightsReportExtension: DeviceActivityReportExtension {
    var body: some DeviceActivityReportScene {
        InsightsReportScene(context: DeviceActivityReport.Context(InsightsReportContext.today)) { snapshot in
            InsightsReportView(snapshot: snapshot)
        }
        InsightsReportScene(context: DeviceActivityReport.Context(InsightsReportContext.sevenDays)) { snapshot in
            InsightsReportView(snapshot: snapshot)
        }
    }
}

private struct InsightsReportScene<Content: View>: @preconcurrency DeviceActivityReportScene {
    let context: DeviceActivityReport.Context
    let content: (InsightsSnapshot) -> Content

    func makeConfiguration(
        representing data: DeviceActivityResults<DeviceActivityData>
    ) async -> InsightsSnapshot {
        var totalDuration: TimeInterval = 0
        var applicationDurations: [ManagedSettings.Application: TimeInterval] = [:]
        var categoryDurations: [ManagedSettings.ActivityCategory: TimeInterval] = [:]
        var applicationNames: [ManagedSettings.Application: String] = [:]
        var categoryNames: [ManagedSettings.ActivityCategory: String] = [:]
        var segments: [InsightsTimeSegment] = []
        var calendar = Calendar.autoupdatingCurrent
        calendar.timeZone = .autoupdatingCurrent
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = .current
        formatter.dateFormat = context.rawValue == InsightsReportContext.sevenDays ? "EEE" : "ha"

        for await deviceData in data {
            for await segment in deviceData.activitySegments {
                totalDuration += segment.totalActivityDuration
                let segmentLabel = formatter.string(from: segment.dateInterval.start)
                segments.append(InsightsTimeSegment(label: segmentLabel, duration: segment.totalActivityDuration))

                for await category in segment.categories {
                    let categoryIdentity = category.category
                    categoryNames[categoryIdentity] = categoryIdentity.localizedDisplayName ?? "Category"
                    categoryDurations[categoryIdentity, default: 0] += category.totalActivityDuration
                    for await application in category.applications {
                        let applicationIdentity = application.application
                        applicationNames[applicationIdentity] = applicationIdentity.localizedDisplayName ?? "App"
                        applicationDurations[applicationIdentity, default: 0] += application.totalActivityDuration
                    }
                }
            }
        }

        return InsightsSnapshot(
            totalDuration: totalDuration,
            applications: InsightsFormatter.disambiguated(InsightsFormatter.sorted(applicationDurations.map {
                InsightsUsageItem(name: applicationNames[$0.key] ?? "App", duration: $0.value)
            })),
            categories: InsightsFormatter.disambiguated(InsightsFormatter.sorted(categoryDurations.map {
                InsightsUsageItem(name: categoryNames[$0.key] ?? "Category", duration: $0.value)
            })),
            segments: segments
        )
    }
}

private struct InsightsReportView: View {
    let snapshot: InsightsSnapshot

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(InsightsFormatter.duration(snapshot.totalDuration))
                    .font(.largeTitle.weight(.semibold))
                    .foregroundStyle(.white)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityLabel("Total screen time \(InsightsFormatter.duration(snapshot.totalDuration))")

                Text("Screen Time reported by Apple")
                    .font(.subheadline)
                    .foregroundStyle(Color.white.opacity(0.7))
                    .accessibilityElement(children: .combine)

                if snapshot.totalDuration == 0 {
                    Text("No Screen Time data is available for this period.")
                        .font(.body)
                        .foregroundStyle(Color.white.opacity(0.75))
                        .padding(.top, 8)
                } else {
                    InsightsReportList(title: "Apps", items: snapshot.applications)
                    InsightsReportList(title: "Categories", items: snapshot.categories)
                    if !snapshot.segments.isEmpty {
                        InsightsReportList(
                            title: "By time",
                            items: snapshot.segments.map { InsightsUsageItem(name: $0.label, duration: $0.duration) }
                        )
                    }
                }
            }
            .padding(20)
        }
        .background(Color(red: 0.035, green: 0.047, blue: 0.11).ignoresSafeArea())
        .preferredColorScheme(.dark)
    }
}

private struct InsightsReportList: View {
    let title: String
    let items: [InsightsUsageItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.caption.weight(.bold))
                .foregroundStyle(Color(red: 0.76, green: 0.69, blue: 0.98))
                .accessibilityAddTraits(.isHeader)
            ForEach(Array(items.prefix(8)), id: \.name) { item in
                HStack {
                    Text(item.name)
                        .foregroundStyle(.white)
                    Spacer()
                    Text(InsightsFormatter.duration(item.duration))
                        .foregroundStyle(Color.white.opacity(0.7))
                }
                .font(.body)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(item.name), \(InsightsFormatter.duration(item.duration))")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(red: 0.075, green: 0.095, blue: 0.19), in: RoundedRectangle(cornerRadius: 18))
    }
}
