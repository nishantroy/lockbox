import SwiftUI

struct SettingsView: View {
    @ObservedObject var coordinator: ScreenTimeCoordinator
    @ObservedObject var companion: CompanionCoordinator
    @State private var showingEmergencyReset = false

    private var bedtimeValue: String {
        guard coordinator.recurringEnabledIntent else { return "Off" }
        return RuntimeBedtimeSummary.window(
            start: LockboxClockTime.runtimeTime(from: coordinator.savedStartComponents),
            end: LockboxClockTime.runtimeTime(from: coordinator.savedEndComponents)
        )
    }

    private var blockedValue: String {
        coordinator.savedRestrictionsSummary
    }

    var body: some View {
        LockboxScrollView {
            LockboxPageHeader(title: "Settings")

            if coordinator.isConfigured {
                LockboxRowGroup {
                    NavigationLink {
                        BedtimeScheduleView(coordinator: coordinator)
                    } label: {
                        LockboxNavigationRowLabel(title: "Bedtime", value: bedtimeValue)
                    }
                    .buttonStyle(.plain)
                    LockboxRowDivider()
                    NavigationLink {
                        ConfigurationEditorView(coordinator: coordinator, isInitialSetup: false, sections: .restrictions)
                    } label: {
                        LockboxNavigationRowLabel(title: "What gets blocked", value: blockedValue)
                    }
                    .buttonStyle(.plain)
                }
            } else {
                Label("Finish setup from the Lockbox tab", systemImage: "info.circle")
                    .foregroundStyle(LockboxTheme.secondary)
            }

#if canImport(CompanionKit)
            SettingsNameCard(companion: companion)
#endif

            LockboxCard {
                VStack(alignment: .leading, spacing: 12) {
                    LockboxSectionLabel("Safety review", systemImage: "checkmark.shield")
                    NavigationLink {
                        SafetyAssistantView(coordinator: coordinator)
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "list.clipboard")
                                .foregroundStyle(LockboxTheme.accent)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Review essentials and coverage")
                                    .font(.subheadline.weight(.semibold))
                                Text("Check you can still reach essentials before you block more.")
                                    .font(.footnote)
                                    .foregroundStyle(LockboxTheme.secondary)
                                    .multilineTextAlignment(.leading)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(LockboxTheme.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens a local checklist. It does not change restrictions or test emergency services.")

                    Divider().overlay(LockboxTheme.border)
                    Button(role: .destructive) {
                        showingEmergencyReset = true
                    } label: {
                        Text("Emergency reset")
                            .font(.body)
                            .foregroundStyle(LockboxTheme.destructive)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Asks to confirm. Ends any lock and erases your bedtime and blocked apps.")
                    .accessibilityIdentifier("settings.emergencyReset")
                    .confirmationDialog(
                        "Reset Lockbox on this phone?",
                        isPresented: $showingEmergencyReset,
                        titleVisibility: .visible
                    ) {
                        Button("Reset Lockbox", role: .destructive) {
                            coordinator.emergencyReset()
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("This ends any lock right away and erases your bedtime and blocked apps on this phone. You’ll need to set them up again.")
                    }
                    Text("Only for when Lockbox is stuck. To end a lock early, use Recovery.")
                        .font(.footnote)
                        .foregroundStyle(LockboxTheme.secondary)
                }
            }

            LockboxCard {
                VStack(alignment: .leading, spacing: 12) {
                    LockboxSectionLabel("Recovery", systemImage: "arrow.uturn.backward.circle")
                    LockboxValueRow(label: "Wait", value: "15 minutes")
                    Text("Ending a lock early takes a 15-minute wait, then your confirmation. Future bedtimes still happen.")
                        .font(.footnote)
                        .foregroundStyle(LockboxTheme.secondary)
                }
            }

            WindDownCard(coordinator: coordinator)

            LockboxCard {
                VStack(alignment: .leading, spacing: 12) {
                    LockboxSectionLabel("Live Activity", systemImage: "rectangle.inset.filled.and.person.filled")
                    Toggle("Show on Lock Screen", isOn: Binding(
                        get: { coordinator.liveActivityEnabled },
                        set: { coordinator.setLiveActivityEnabled($0) }
                    ))
                    .tint(LockboxTheme.accent)
                    Text("Shows when your lock ends. It’s display only. If you force-quit Lockbox, it can stay on screen until you open the app again.")
                        .font(.footnote)
                        .foregroundStyle(LockboxTheme.secondary)
                }
            }

#if DEBUG
            LockboxRowGroup {
                NavigationLink {
                    DeveloperSettingsView(coordinator: coordinator, companion: companion)
                } label: {
                    LockboxNavigationRowLabel(title: "Developer")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings.developerRow")
            }
#endif
        }
        .lockboxScreen()
    }
}

/// Wind-down reminder controls. Shown inline in Settings and as its own page
/// from the Lockbox tab, so that row no longer pushes a second Settings.
struct WindDownCard: View {
    @ObservedObject var coordinator: ScreenTimeCoordinator
    var showsLabel = true

    var body: some View {
        LockboxCard {
            VStack(alignment: .leading, spacing: 14) {
                if showsLabel {
                    LockboxSectionLabel("Wind-down", systemImage: "bell.badge")
                }
                Toggle("Wind-down reminders", isOn: Binding(
                    get: { coordinator.windDownEnabled },
                    set: { coordinator.setWindDownEnabled($0) }
                ))
                .tint(LockboxTheme.accent)
                if coordinator.windDownEnabled {
                    Stepper(value: Binding(
                        get: { coordinator.windDownLeadMinutes },
                        set: { coordinator.setWindDownLeadMinutes($0) }
                    ), in: coordinator.windDownLeadChoices, step: 5) {
                        Text("Remind me \(coordinator.windDownLeadMinutes) min before")
                    }
                }
                Text("A reminder before your bedtime starts.")
                    .font(.footnote)
                    .foregroundStyle(LockboxTheme.secondary)
                switch NotificationAccessPresentation(state: coordinator.windDownAuthorizationStatus) {
                case .request:
                    Button("Allow notifications") {
                        Task { await coordinator.requestWindDownNotificationAuthorization() }
                    }
                    .buttonStyle(LockboxActionButtonStyle(emphasis: .secondary))
                    .accessibilityHint("Requests notification permission for wind-down reminders")
                case .granted:
                    Label("Notifications are enabled for wind-down reminders.", systemImage: "checkmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(LockboxTheme.focus)
                        .accessibilityElement(children: .combine)
                case .denied:
                    Text("Notifications are denied for Phone Lockbox. Enable them in the iOS Settings app to receive wind-down reminders.")
                        .font(.footnote)
                        .foregroundStyle(LockboxTheme.secondary)
                        .accessibilityElement(children: .combine)
                case .unavailable:
                    Text("Notification access is unavailable. Wind-down reminders cannot be scheduled.")
                        .font(.footnote)
                        .foregroundStyle(LockboxTheme.secondary)
                        .accessibilityElement(children: .combine)
                }
                LockboxValueRow(label: "Notification access", value: coordinator.windDownAuthorizationStatus)
                if coordinator.windDownEnabled {
                    Text(coordinator.pendingWindDownNotificationCount == 0
                         ? "No reminder is currently scheduled."
                         : "You’ll be reminded \(coordinator.windDownLeadMinutes) minutes before bedtime.")
                        .font(.footnote)
                        .foregroundStyle(LockboxTheme.secondary)
                }
                if let error = coordinator.ambientError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(LockboxTheme.attention)
                }
            }
        }
    }
}

struct WindDownSettingsView: View {
    @ObservedObject var coordinator: ScreenTimeCoordinator

    var body: some View {
        LockboxScrollView {
            LockboxPageHeader(title: "Wind-down")
            WindDownCard(coordinator: coordinator, showsLabel: false)
        }
        .lockboxScreen()
    }
}

private enum NotificationAccessPresentation {
    case request
    case granted
    case denied
    case unavailable

    init(state: String) {
        switch state {
        case "Not requested": self = .request
        case "Authorized", "Provisional", "Ephemeral": self = .granted
        case "Denied": self = .denied
        default: self = .unavailable
        }
    }
}

#if DEBUG
/// Developer tools live on their own page so the everyday Settings list
/// stays short.
private struct DeveloperSettingsView: View {
    @ObservedObject var coordinator: ScreenTimeCoordinator
    @ObservedObject var companion: CompanionCoordinator

    var body: some View {
        LockboxScrollView {
            LockboxPageHeader(title: "Developer")
            DeveloperToolsSection(coordinator: coordinator, companion: companion)
        }
        .lockboxScreen()
    }
}

private struct DeveloperToolsSection: View {
    @ObservedObject var coordinator: ScreenTimeCoordinator
    @ObservedObject var companion: CompanionCoordinator
    @State private var showingDeveloperUnlock = false
    @State private var showingDesignGallery = false
    @State private var relayURLDraft = ""
    @State private var showingResetAnchorsConfirmation = false
    @State private var showingDiscardFriendReleaseConfirmation = false

    var body: some View {
        LockboxCard {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Friend approval can end locks (prototype)", isOn: $companion.friendApprovalCanEndLocksEnabled)
                        .tint(LockboxTheme.accent)
                    Text("Off by default. When on, the People tab lets you end your own lock from a trusted person's approval, with a confirmation. When off, the People tab behaves exactly as before: approvals are shown, but never end the lock.")
                        .font(.footnote)
                        .foregroundStyle(LockboxTheme.secondary)
                    if coordinator.pendingFriendReleaseIntent != nil {
                        Button("Discard pending friend release", role: .destructive) {
                            showingDiscardFriendReleaseConfirmation = true
                        }
                        .buttonStyle(LockboxActionButtonStyle(emphasis: .destructive))
                        .confirmationDialog(
                            "Discard the pending friend release?",
                            isPresented: $showingDiscardFriendReleaseConfirmation,
                            titleVisibility: .visible
                        ) {
                            Button("Discard pending friend release", role: .destructive) {
                                companion.discardPendingFriendRelease(coordinator: coordinator)
                            }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("This clears the pending request locally without ever using it. The lock stays on until it ends some other way.")
                        }
                        // R5 Slice B2c review (R2-2): never discard out from
                        // under an in-progress `use` attempt.
                        .disabled(companion.hasFriendReleaseFlightInFlight)
                        Text(companion.hasFriendReleaseFlightInFlight
                             ? "A friend-release attempt is in progress; wait for it to finish before discarding."
                             : "Clears a durably pending end-lock request without ever using it. Use only if it stays stuck (for example the request or approval disappeared from the inbox).")
                            .font(.footnote)
                            .foregroundStyle(LockboxTheme.secondary)
                    }
                }

                Divider().overlay(LockboxTheme.border)

                VStack(alignment: .leading, spacing: 8) {
                    Text("Companion relay address")
                        .font(.subheadline.weight(.semibold))
                    TextField(CompanionCoordinator.defaultRelayBaseURLString, text: $relayURLDraft)
                        .textFieldStyle(.lockbox)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        #endif
                        .onAppear { relayURLDraft = companion.relayBaseURLString }
                        .onSubmit { applyRelayURL() }
                        .accessibilityLabel("Companion relay address")
                        .accessibilityHint("Defaults to the prototype relay")
                    Button("Save relay address") { applyRelayURL() }
                        .buttonStyle(LockboxActionButtonStyle(emphasis: .secondary))
                    Text("Defaults to the prototype relay. Change it only to test a local relay (http://127.0.0.1:8002 or your Mac's LAN address).")
                        .font(.footnote)
                        .foregroundStyle(LockboxTheme.secondary)
                    Button("Reset relay anchors", role: .destructive) {
                        showingResetAnchorsConfirmation = true
                    }
                    .buttonStyle(LockboxActionButtonStyle(emphasis: .destructive))
                    .confirmationDialog(
                        "Reset relay anchors?",
                        isPresented: $showingResetAnchorsConfirmation,
                        titleVisibility: .visible
                    ) {
                        Button("Reset relay anchors", role: .destructive) {
                            companion.resetRelayAnchors()
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Development-only. This clears rollback/fork protection checkpoints; a real regression or fork from the relay would go undetected until a new checkpoint is established.")
                    }
                    Text("Clears the on-device rollback/fork protection checkpoints. Development use only — after a reset, a real regression or fork from the relay would no longer be detected until a new checkpoint is established.")
                        .font(.footnote)
                        .foregroundStyle(LockboxTheme.secondary)
                    NavigationLink {
                        CompanionPrototypeView()
                    } label: {
                        HStack {
                            Label("Companion protocol demo", systemImage: "network")
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(LockboxTheme.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens a low-level, simulated-relay protocol demo. It is separate from the real People tab and does not use the relay address above.")
                    Text("A low-level protocol demo against a simulated, in-memory relay — separate from the real People tab above.")
                        .font(.footnote)
                        .foregroundStyle(LockboxTheme.secondary)
                }

                Divider().overlay(LockboxTheme.border)

                Button {
                    showingDesignGallery = true
                } label: {
                    HStack {
                        Label("Open design gallery", systemImage: "paintpalette")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(LockboxTheme.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens static theme and Lockbox fixture previews. It does not change restrictions.")
                Text("Static design gallery — does not change restrictions.")
                    .font(.footnote)
                    .foregroundStyle(LockboxTheme.secondary)

                Divider().overlay(LockboxTheme.border)

                NavigationLink {
                    AmbientPrototypeView()
                } label: {
                    HStack {
                        Label("Ambient standalone screen", systemImage: "waveform.path.ecg")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(LockboxTheme.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Text("Prototype wind-down and Live Activity controls are intentionally separate from the saved lock. They never apply or release restrictions.")
                    .font(.footnote)
                    .foregroundStyle(LockboxTheme.secondary)

                Button {
                    coordinator.startImmediateTestLock()
                } label: {
                    Label(
                        coordinator.testScheduleActive ? "Prototype test is active" : "Start prototype test",
                        systemImage: coordinator.testScheduleActive ? "checkmark.circle.fill" : "bolt.fill"
                    )
                }
                .buttonStyle(LockboxActionButtonStyle(emphasis: .secondary))
                .disabled(!coordinator.canApplySelection || coordinator.testScheduleActive || coordinator.hasOSRegistration || coordinator.recurringEnabledIntent || !coordinator.isAuthorized)
                Text(coordinator.testScheduleActive
                     ? "This developer restriction remains until Developer unlock now is used."
                     : "The prototype test is not part of normal Lockbox operation and is mutually exclusive with recurring monitoring.")
                    .font(.footnote)
                    .foregroundStyle(LockboxTheme.secondary)

                if coordinator.recurringEnabledIntent || coordinator.hasOSRegistration {
                    Button("Disable recurring schedule", role: .destructive) {
                        coordinator.stopSchedule()
                    }
                    .buttonStyle(LockboxActionButtonStyle(emphasis: .destructive))
                }
                Button("Developer unlock now", role: .destructive) {
                    showingDeveloperUnlock = true
                }
                .buttonStyle(LockboxActionButtonStyle(emphasis: .destructive))
                .confirmationDialog(
                    "Unlock current Phone Lockbox sessions?",
                    isPresented: $showingDeveloperUnlock,
                    titleVisibility: .visible
                ) {
                    Button("Developer unlock now", role: .destructive) {
                        coordinator.developerUnlockNow()
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Developer-only escape hatch. This releases current Phone Lockbox sessions immediately and does not prove that other owners or system restrictions are cleared.")
                }
                Text("Use these controls only for development cleanup. Manual cleanup is not proof of automatic release.")
                    .font(.footnote)
                    .foregroundStyle(LockboxTheme.secondary)

                if coordinator.legacyRegistrationNeedsReview {
                    Label("Legacy monitoring ownership needs explicit cleanup; do not assume the phone is unlocked.", systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(LockboxTheme.attention)
                }

                DiagnosticsSection(coordinator: coordinator)
            }
        }
        .fullScreenCover(isPresented: $showingDesignGallery) {
            DesignGalleryView()
        }
    }

    private func applyRelayURL() {
        let trimmed = relayURLDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, URL(string: trimmed) != nil else {
            relayURLDraft = companion.relayBaseURLString
            return
        }
        companion.relayBaseURLString = trimmed
    }
}
#endif

#if canImport(CompanionKit)
/// The one name trusted people see on invites and requests.
private struct SettingsNameCard: View {
    @ObservedObject var companion: CompanionCoordinator
    @State private var draft = ""

    private var trimmed: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isValid: Bool { CompanionCoordinator.validatedDisplayName(draft) != nil }
    private var isChanged: Bool { trimmed != companion.displayName }

    var body: some View {
        LockboxCard {
            VStack(alignment: .leading, spacing: 12) {
                LockboxSectionLabel("Your name", systemImage: "person.crop.circle")
                TextField("e.g. Sam", text: $draft)
                    .textFieldStyle(.lockbox)
                    .submitLabel(.done)
                    .onSubmit(save)
                    .accessibilityLabel("Your name")
                    .accessibilityIdentifier("settings.nameField")
                if isChanged {
                    if isValid {
                        Button("Save name", action: save)
                            .buttonStyle(LockboxActionButtonStyle(emphasis: .secondary))
                            .accessibilityIdentifier("settings.saveNameButton")
                    } else if !trimmed.isEmpty {
                        Text("Use 40 characters or fewer, with no special characters.")
                            .font(.footnote)
                            .foregroundStyle(LockboxTheme.attention)
                    }
                }
                Text("Trusted people see this name on invites and requests.")
                    .font(.footnote)
                    .foregroundStyle(LockboxTheme.secondary)
            }
        }
        .onAppear { draft = companion.displayName }
        // The view stays alive in the tab view, so follow a name set elsewhere
        // unless the user is mid-edit (draft differs from the old value).
        .onChange(of: companion.displayName) { old, new in
            if draft == old || draft.isEmpty { draft = new }
        }
    }

    private func save() {
        if companion.setDisplayName(draft) { draft = companion.displayName }
    }
}
#endif
