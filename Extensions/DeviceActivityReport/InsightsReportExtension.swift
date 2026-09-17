import DeviceActivity
import InsightsKit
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
        var applicationDurations: [String: TimeInterval] = [:]
        var categoryDurations: [String: TimeInterval] = [:]
        var segments: [InsightsTimeSegment] = []
        let formatter = DateFormatter()
        formatter.dateFormat = context.rawValue == InsightsReportContext.sevenDays ? "EEE" : "ha"

        for await deviceData in data {
            for await segment in deviceData.activitySegments {
                totalDuration += segment.totalActivityDuration
                let segmentLabel = formatter.string(from: segment.dateInterval.start)
                segments.append(InsightsTimeSegment(label: segmentLabel, duration: segment.totalActivityDuration))

                for await category in segment.categories {
                    let categoryName = category.category.localizedDisplayName ?? "Category"
                    categoryDurations[categoryName, default: 0] += category.totalActivityDuration
                    for await application in category.applications {
                        let applicationName = application.application.localizedDisplayName ?? "App"
                        applicationDurations[applicationName, default: 0] += application.totalActivityDuration
                    }
                }
            }
        }

        return InsightsSnapshot(
            totalDuration: totalDuration,
            applications: InsightsFormatter.sorted(applicationDurations.map { InsightsUsageItem(name: $0.key, duration: $0.value) }),
            categories: InsightsFormatter.sorted(categoryDurations.map { InsightsUsageItem(name: $0.key, duration: $0.value) }),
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
                    .font(.system(size: 32, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .accessibilityLabel("Total screen time \(InsightsFormatter.duration(snapshot.totalDuration))")

                Text("Screen Time reported by Apple")
                    .font(.subheadline)
                    .foregroundStyle(Color.white.opacity(0.7))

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
            Text(title.uppercased())
                .font(.caption.weight(.bold))
                .tracking(1.1)
                .foregroundStyle(Color(red: 0.76, green: 0.69, blue: 0.98))
            ForEach(Array(items.prefix(8)), id: \.name) { item in
                HStack {
                    Text(item.name)
                        .foregroundStyle(.white)
                    Spacer()
                    Text(InsightsFormatter.duration(item.duration))
                        .foregroundStyle(Color.white.opacity(0.7))
                }
                .font(.subheadline)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(red: 0.075, green: 0.095, blue: 0.19), in: RoundedRectangle(cornerRadius: 18))
    }
}
