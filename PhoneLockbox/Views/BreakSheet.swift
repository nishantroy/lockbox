import SwiftUI

// Temporary break ("Take a break") UI. All break views live in this file so
// the active-lock screen only needs two insertion lines:
//
//     BreakStatusCard(coordinator: coordinator, now: now)
//     TakeBreakRow(coordinator: coordinator)
//
// Each renders nothing when it does not apply. See docs/temporary-break.md.

/// Active-lock row that opens the break sheet. Hidden while on a break (the
/// status card replaces it); disabled, with the reason, when no break can
/// start.
struct TakeBreakRow: View {
    @ObservedObject var coordinator: ScreenTimeCoordinator
    @State private var showingSheet = false

    var body: some View {
        if coordinator.hasActiveLock && !coordinator.isOnBreak {
            LockboxCard {
                VStack(alignment: .leading, spacing: 12) {
                    LockboxSectionLabel("Need a few minutes?", systemImage: "cup.and.saucer")
                    if let reason = coordinator.breakUnavailableReason {
                        LockboxHelpText(reason)
                    } else {
                        LockboxHelpText(availableHelp)
                    }
                    Button {
                        showingSheet = true
                    } label: {
                        HStack {
                            Text("Take a break")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(LockboxTheme.textSecondary)
                                .accessibilityHidden(true)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!coordinator.canStartBreak)
                    .opacity(coordinator.canStartBreak ? 1 : 0.45)
                    .accessibilityHint(coordinator.breakUnavailableReason ?? "Unlocks your apps for a few minutes, then locks them again.")
                }
            }
            .sheet(isPresented: $showingSheet) {
                BreakSheet(coordinator: coordinator)
            }
        }
    }

    private var availableHelp: String {
        let left = coordinator.breaksRemaining
        let breaks = left == 1 ? "1 break" : "\(left) breaks"
        return "Unlock for 5, 10 or 15 minutes. Lockbox locks again on its own. \(breaks) left for this lock."
    }
}

/// Shown instead of `TakeBreakRow` while a break suspends the lock.
struct BreakStatusCard: View {
    @ObservedObject var coordinator: ScreenTimeCoordinator
    let now: Date

    /// The hero circle already shows the re-lock time; this card says what
    /// happens after it, so the lock's own end stays visible during a break.
    private func breakDetail(breakEnd: Date) -> String {
        let relock = "They lock again \(RuntimeTimeFormat.string(breakEnd, now: now, style: .atPhrase))"
        guard let lockEnd = coordinator.activeLockEnd, lockEnd > breakEnd else { return relock + "." }
        return relock + ". This lock still ends \(RuntimeTimeFormat.string(lockEnd, now: now, style: .atPhrase))."
    }

    var body: some View {
        if let end = coordinator.activeBreakEnd {
            LockboxCard {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top, spacing: 11) {
                        Image(systemName: "lock.open.fill")
                            .foregroundStyle(LockboxTheme.attention)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Your apps are open")
                                .font(.subheadline.weight(.semibold))
                            Text(breakDetail(breakEnd: end))
                                .font(.subheadline)
                                .foregroundStyle(LockboxTheme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    Button {
                        coordinator.resumeFromBreak()
                    } label: {
                        Label("Lock again now", systemImage: "lock.fill")
                    }
                    .buttonStyle(LockboxActionButtonStyle(emphasis: .secondary))
                }
            }
        }
    }
}

/// "Take a break" confirmation for an active committed lock. The coordinator
/// persists the break, registers the OS re-lock route and only then suspends
/// this app's named policy.
struct BreakSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var coordinator: ScreenTimeCoordinator
    @State private var minutes: Int
    @State private var attempted = false

    init(coordinator: ScreenTimeCoordinator) {
        _coordinator = ObservedObject(wrappedValue: coordinator)
        _minutes = State(initialValue: ScreenTimeCoordinator.breakDurationChoices.first ?? 5)
    }

    var body: some View {
        NavigationStack {
            // Re-evaluate the proposed re-lock time as the clock moves.
            TimelineView(.periodic(from: .now, by: 15)) { context in
                content(now: context.date)
            }
            .navigationTitle("Take a break")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onChange(of: coordinator.isOnBreak) { _, onBreak in
                if attempted && onBreak { dismiss() }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .lockboxScreen()
    }

    private func content(now: Date) -> some View {
        LockboxScrollView {
            LockboxCard {
                VStack(alignment: .leading, spacing: 16) {
                    LockboxSectionLabel("How long?")
                    Picker("Break length", selection: $minutes) {
                        ForEach(ScreenTimeCoordinator.breakDurationChoices, id: \.self) { choice in
                            Text("\(choice) min").tag(choice)
                        }
                    }
                    .pickerStyle(.segmented)

                    Text(explanation(now: now))
                        .font(.subheadline)
                        .foregroundStyle(LockboxTheme.primary)
                        .fixedSize(horizontal: false, vertical: true)

                    LockboxValueRow(
                        label: "Breaks left for this lock",
                        value: "\(coordinator.breaksRemaining) of \(RuntimeBreakPolicy.maximumBreaksPerLock)"
                    )
                }
            }

            if attempted, let error = coordinator.lastError {
                LockboxAttentionNote(error)
            } else if let reason = coordinator.breakUnavailableReason {
                LockboxHelpText(reason)
            }

            Button {
                attempted = true
                coordinator.startBreak(minutes: minutes)
            } label: {
                Label("Unlock for \(minutes) minutes", systemImage: "lock.open.fill")
                    .frame(minHeight: 52)
            }
            .buttonStyle(LockboxActionButtonStyle(emphasis: .primary))
            .disabled(!coordinator.canStartBreak || coordinator.breakProposedEnd(minutes: minutes, at: now) == nil)
        }
    }

    private func explanation(now: Date) -> String {
        guard let end = coordinator.breakProposedEnd(minutes: minutes, at: now) else {
            return "A break isn't available right now."
        }
        let time = RuntimeTimeFormat.string(end, now: now, style: .atPhrase)
        let requested = now.addingTimeInterval(TimeInterval(minutes * 60))
        if end < requested.addingTimeInterval(-1) {
            return "Your apps unlock now. Your lock ends \(time), so this break lasts until then."
        }
        return "Your apps unlock now and lock again automatically \(time)."
    }
}
