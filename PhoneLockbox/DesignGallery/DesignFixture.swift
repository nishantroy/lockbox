import Foundation
import FamilyControls

/// In-memory states for simulator design QA (`-LockboxDesignFixture <state>`).
///
/// Screen Time authorization and the FamilyActivityPicker cannot complete in
/// the simulator, so the real dashboard, active-lock and recovery screens are
/// otherwise unreachable there. A fixture never exists outside a Debug
/// simulator build: on device `fromLaunchArguments()` is always nil, and the
/// coordinator runs with no store, registration or Managed Settings access.
enum DesignFixture: String {
    case unlocked
    case focus
    case bedtime
    case recovery
    case recoveryReady
    case onBreak
    case unconfigured

    static func fromLaunchArguments() -> DesignFixture? {
#if DEBUG && targetEnvironment(simulator)
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-LockboxDesignFixture"),
              arguments.indices.contains(index + 1) else { return nil }
        return DesignFixture(rawValue: arguments[index + 1])
#else
        return nil
#endif
    }

    func document(now: Date) -> RuntimeStoreDocument {
        var document = RuntimeStoreDocument()
        guard self != .unconfigured else { return document }
        let selectionData = (try? JSONEncoder().encode(FamilyActivitySelection(includeEntireCategory: true))) ?? Data()
        let summary = RuntimeSelectionSummary(applicationCount: 6, categoryCount: 2, webDomainCount: 0)
        let configuration = RuntimeConfiguration(
            revision: 1,
            start: RuntimeTime(hour: 22, minute: 30),
            end: RuntimeTime(hour: 7, minute: 0),
            mode: .blockSelected,
            selectionSummary: summary,
            selectionData: selectionData
        )
        document.configuration = configuration
        document.recurringEnabledIntent = true
        let policy = RuntimePolicySnapshot(mode: .blockSelected, selectionSummary: summary, selectionData: selectionData)
        switch self {
        case .unlocked, .unconfigured:
            break
        case .focus, .recovery, .recoveryReady, .onBreak:
            let session = RuntimeSession(
                origin: .manual,
                start: now.addingTimeInterval(-20 * 60),
                end: now.addingTimeInterval(70 * 60),
                sourceRevision: 1,
                policy: policy,
                purpose: .focus
            )
            document.sessions = [session]
            document.manualRegistrationActive = true
            document.manualRoute = RuntimeManualRouteBinding(sessionID: session.id, registeredStart: session.start, registeredEnd: session.end)
            if self == .onBreak {
                document.breaks = [RuntimeBreakRecord(
                    sessionIDs: [session.id],
                    startedAt: now.addingTimeInterval(-3 * 60),
                    plannedEnd: now.addingTimeInterval(7 * 60),
                    routeConfirmed: true
                )]
            } else if self != .focus {
                let requestedAt = now.addingTimeInterval(self == .recovery ? -4 * 60 : -16 * 60)
                document.recoveryCommitment = try? RecoveryCommitment(sessionIDs: [session.id], requestedAt: requestedAt)
            }
        case .bedtime:
            document.sessions = [RuntimeSession(
                origin: .scheduled,
                start: now.addingTimeInterval(-45 * 60),
                end: now.addingTimeInterval(8 * 60 * 60),
                sourceRevision: 1,
                policy: policy,
                purpose: .bedtime
            )]
        }
        return document
    }
}
