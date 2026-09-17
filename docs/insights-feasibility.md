# Screen Time Insights feasibility candidate

Status: source-only R7.1 candidate; not a platform or device acceptance result.

Phone Lockbox now has a prominent **Insights** entry inside the Lockbox tab (there is no fourth top-level tab), with Today and 7 days filters. The app embeds a native `DeviceActivityReport` extension. Each filter sends a `DeviceActivityFilter` to the extension (`hourly` segments for Today and `daily` segments for the seven-civil-day interval). Filter windows are rebuilt on foreground, civil-day rollover, and significant timezone/locale changes from the user's autoupdating current civil calendar and current timezone. Pure calendar tests may use explicitly Gregorian fixtures for deterministic boundary cases; that fixture choice does not describe production behavior. The extension renders only values delivered to `DeviceActivityReportScene.makeConfiguration`: total activity duration, localized app/category display names with their durations, and the returned time segments.

The report extension is a read-only privacy boundary. It does not write to the App Group, persist a report, export raw usage, retain Screen Time tokens or bundle identifiers, send telemetry, or couple to Lockbox enforcement/session state. Pickups and notifications are deliberately not rendered. No metric is inferred when Apple does not provide it.

## Availability limits

- Screen Time report data is Apple-managed and requires Screen Time authorization. The Insights surface does not request authorization and does not change Lockbox rules.
- A denied or not-yet-determined authorization shows an unavailable explanation. A report that has no returned activity shows no-data copy rather than zero inferred usage.
- Screen Time data is not available as a general-purpose usage database. Report-extension delivery, coverage, freshness, app/category labels, simulator behavior, and retention are controlled by the OS and require device validation. Distinct Apple application/category identities are kept only transiently while aggregating the report; duplicate localized labels receive safe presentation suffixes, and no identity is persisted or exported.
- The simulator cannot provide representative personal Screen Time data. Static SwiftUI previews are included for layout review only and are not usage evidence.
- The report is presentation-only. It does not enforce, release, schedule, or modify Managed Settings and does not prove that Lockbox restrictions were effective.
- Apple API availability and entitlement behavior can differ by OS release and device authorization state. This source candidate must not be described as supporting raw-data export, arbitrary identifiers, pickups, notifications, or a heatmap beyond the segments returned by the report.

The candidate remains behind no remote service and has no analytics SDK. The report uses semantic Dynamic Type text and VoiceOver-combinable rows within the selected always-dark Midnight presentation. A future R7 gate still requires target-OS/device evidence, privacy inspection, and VoiceOver/Dynamic Type review before treating Insights as a supported product capability.
