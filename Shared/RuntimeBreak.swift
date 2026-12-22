import Foundation

/// Tunable product constants for the "Take a break" temporary unlock. A break
/// suspends this app's named Managed Settings for a short bounded interval
/// without releasing, ending or extending any committed session.
public enum RuntimeBreakPolicy {
    /// How far before a break's start the clock may read (ordinary clock
    /// corrections) before the break stops suspending enforcement.
    public static let clockRollbackTolerance: TimeInterval = 120

    /// Owner-facing duration choices, in minutes.
    public static let durationChoicesMinutes: [Int] = [5, 10, 15]
    /// Breaks are counted against the current lock (its session IDs). A new
    /// lock starts with a fresh allowance.
    public static let maximumBreaksPerLock = 3
    /// DeviceActivity rejects intervals shorter than 15 minutes, so the
    /// automatic re-lock route is registered as [breakEnd - 16 min, breakEnd]
    /// (one minute of margin over the documented minimum). Only
    /// `intervalDidEnd` is meaningful; the start may be in the past.
    public static let deviceActivityMinimumInterval: TimeInterval = 16 * 60
    /// A break is not offered when the lock ends sooner than this anyway.
    public static let minimumRemainingLock: TimeInterval = 60
    /// A monitor end callback this close to the planned end is treated as the
    /// genuine end. A one-shot route fires its end once, so wrongly treating a
    /// slightly early genuine callback as stale would leave the phone unlocked
    /// (DeviceActivity appears to evaluate at minute granularity). Re-locking
    /// up to two minutes early is the safe failure.
    public static let endCallbackTolerance: TimeInterval = 120
    /// Bounded local history retained for later accountability surfaces.
    public static let historyLimit = 32
    /// Hard storage bound used by document validation.
    public static let storageLimit = 64

    public static var maximumDuration: TimeInterval {
        TimeInterval((durationChoicesMinutes.max() ?? 0) * 60)
    }
}

/// Why a break stopped suspending enforcement. Persisted for history.
public enum RuntimeBreakEndReason: String, Codable, Sendable {
    /// The planned end was reached (OS callback or app reconciliation).
    case expired
    /// The owner chose Resume now.
    case resumed
    /// Recovery confirmation or developer unlock released the lock itself.
    case released
    /// Every session covered by the break ended (natural end wins).
    case lockEnded
    /// A different lock started during the break; enforcement resumed.
    case newLock
    /// The OS no longer held the automatic re-lock route; enforcement resumed.
    case routeLost
}

/// One break for one lock. The open record (endedAt == nil) is the only one
/// that can suspend enforcement, and only after the OS retained its re-lock
/// route (`routeConfirmed`).
public struct RuntimeBreakRecord: Codable, Equatable, Sendable {
    public let id: UUID
    /// The enforcement sessions current when the break started.
    public let sessionIDs: Set<UUID>
    public let startedAt: Date
    /// Planned automatic re-lock instant (capped at the lock end).
    public let plannedEnd: Date
    /// False only between persisting the break and the OS accepting its
    /// re-lock route. An unconfirmed record never suspends enforcement.
    public var routeConfirmed: Bool
    public var endedAt: Date?
    public var endReason: RuntimeBreakEndReason?

    public init(
        id: UUID = UUID(),
        sessionIDs: Set<UUID>,
        startedAt: Date,
        plannedEnd: Date,
        routeConfirmed: Bool = false,
        endedAt: Date? = nil,
        endReason: RuntimeBreakEndReason? = nil
    ) {
        self.id = id
        self.sessionIDs = sessionIDs
        self.startedAt = startedAt
        self.plannedEnd = plannedEnd
        self.routeConfirmed = routeConfirmed
        self.endedAt = endedAt
        self.endReason = endReason
    }

    public var isOpen: Bool { endedAt == nil }

    public func validate() throws {
        guard !sessionIDs.isEmpty,
              startedAt.timeIntervalSinceReferenceDate.isFinite,
              plannedEnd.timeIntervalSinceReferenceDate.isFinite,
              plannedEnd > startedAt,
              plannedEnd.timeIntervalSince(startedAt) <= RuntimeBreakPolicy.maximumDuration + 1,
              (endedAt == nil) == (endReason == nil) else {
            throw RuntimeValidationError.corruptSharedData
        }
        if let endedAt {
            // Clock changes are allowed to make endedAt precede startedAt; a
            // wall-clock anomaly must not make the shared document undecodable.
            guard endedAt.timeIntervalSinceReferenceDate.isFinite else { throw RuntimeValidationError.corruptSharedData }
            // An unconfirmed break is rolled back (removed), never closed.
            guard routeConfirmed else { throw RuntimeValidationError.corruptSharedData }
        }
    }
}

public enum RuntimeBreakError: LocalizedError, Equatable, Sendable {
    case unavailable(RuntimeBreakDecision.Eligibility)
    case unknownBreak

    public var errorDescription: String? {
        switch self {
        case .unavailable(let eligibility): return eligibility.message
        case .unknownBreak: return "That break is no longer current."
        }
    }
}

/// Pure break decisions shared by the app and DeviceActivity monitor. Every
/// Managed Settings adapter consults `suspendsEnforcement` before applying the
/// frozen policy, so no apply path can re-lock during a confirmed break and no
/// path can unlock without one.
public enum RuntimeBreakDecision {
    public enum Eligibility: Equatable, Sendable {
        case available
        case invalidDuration
        case noActiveLock
        case alreadyOnBreak
        case recoveryPending
        case developerTest
        case legacyCleanup
        case limitReached
        case lockEndingSoon

        public var message: String {
            switch self {
            case .available: return "A break is available."
            case .invalidDuration: return "Choose a 5, 10 or 15-minute break."
            case .noActiveLock: return "There is no active lock to take a break from."
            case .alreadyOnBreak: return "You're already on a break."
            case .recoveryPending: return "To take a break, open Recovery and tap Keep my lock first."
            case .developerTest: return "Breaks are unavailable during the developer test restriction."
            case .legacyCleanup: return "Clean up the legacy registration before taking a break."
            case .limitReached: return "You've used all \(RuntimeBreakPolicy.maximumBreaksPerLock) breaks for this lock."
            case .lockEndingSoon: return "This lock ends in less than a minute."
            }
        }
    }

    public static func isValidDuration(minutes: Int) -> Bool {
        RuntimeBreakPolicy.durationChoicesMinutes.contains(minutes)
    }

    public static func openBreak(in document: RuntimeStoreDocument) -> RuntimeBreakRecord? {
        document.breaks.last(where: { $0.isOpen })
    }

    /// The end of the current lock: the latest end among enforcement sessions.
    public static func lockEnd(in document: RuntimeStoreDocument, at date: Date) -> Date? {
        RuntimeCallbackDecision.currentAggregate(document, at: date).map(\.end).max()
    }

    /// The confirmed break that is suspending enforcement right now. A break
    /// never covers a session that started after it, and never outlives its
    /// planned end: at or after that instant every adapter re-applies.
    public static func activeBreak(in document: RuntimeStoreDocument, at date: Date) -> RuntimeBreakRecord? {
        guard date.timeIntervalSinceReferenceDate.isFinite,
              let open = openBreak(in: document),
              open.routeConfirmed,
              date < open.plannedEnd,
              // A clock set back before the break started must not stretch
              // it: treat the break as over and let enforcement resume.
              date >= open.startedAt.addingTimeInterval(-RuntimeBreakPolicy.clockRollbackTolerance) else { return nil }
        let current = Set(RuntimeCallbackDecision.currentAggregate(document, at: date).map(\.id))
        guard !current.isEmpty, current.isSubset(of: open.sessionIDs) else { return nil }
        return open
    }

    public static func suspendsEnforcement(_ document: RuntimeStoreDocument, at date: Date) -> Bool {
        activeBreak(in: document, at: date) != nil
    }

    /// Started breaks that belong to the current lock. Overlap is counted
    /// conservatively: a break taken during any current session counts.
    public static func breaksUsed(in document: RuntimeStoreDocument, at date: Date) -> Int {
        let current = Set(RuntimeCallbackDecision.currentAggregate(document, at: date).map(\.id))
        guard !current.isEmpty else { return 0 }
        return document.breaks.filter { $0.routeConfirmed && !$0.sessionIDs.isDisjoint(with: current) }.count
    }

    public static func breaksRemaining(in document: RuntimeStoreDocument, at date: Date) -> Int {
        max(0, RuntimeBreakPolicy.maximumBreaksPerLock - breaksUsed(in: document, at: date))
    }

    /// Breaks taken during the current lock, oldest first.
    public static func currentLockBreaks(in document: RuntimeStoreDocument, at date: Date) -> [RuntimeBreakRecord] {
        let current = Set(RuntimeCallbackDecision.currentAggregate(document, at: date).map(\.id))
        guard !current.isEmpty else { return [] }
        return document.breaks.filter { $0.routeConfirmed && !$0.sessionIDs.isDisjoint(with: current) }
    }

    /// `minutes == nil` asks whether any break could start now.
    public static func eligibility(
        _ document: RuntimeStoreDocument,
        minutes: Int?,
        at date: Date
    ) -> Eligibility {
        if let minutes, !isValidDuration(minutes: minutes) { return .invalidDuration }
        if document.testLockActive || document.activeOwner == .prototypeTest { return .developerTest }
        if document.legacyRegistrationNeedsReview { return .legacyCleanup }
        if document.recoveryCommitment != nil { return .recoveryPending }
        guard let end = lockEnd(in: document, at: date) else { return .noActiveLock }
        if activeBreak(in: document, at: date) != nil { return .alreadyOnBreak }
        if breaksRemaining(in: document, at: date) == 0 { return .limitReached }
        if end.timeIntervalSince(date) < RuntimeBreakPolicy.minimumRemainingLock { return .lockEndingSoon }
        return .available
    }

    /// The automatic re-lock instant: `minutes` from now, capped at the lock
    /// end so the session's own natural end wins. Session ends never move.
    public static func plannedEnd(minutes: Int, lockEnd: Date, at date: Date) -> Date? {
        guard isValidDuration(minutes: minutes),
              date.timeIntervalSinceReferenceDate.isFinite,
              lockEnd.timeIntervalSinceReferenceDate.isFinite,
              lockEnd > date else { return nil }
        return min(date.addingTimeInterval(TimeInterval(minutes * 60)), lockEnd)
    }

    public static func proposedEnd(_ document: RuntimeStoreDocument, minutes: Int, at date: Date) -> Date? {
        guard let end = lockEnd(in: document, at: date) else { return nil }
        return plannedEnd(minutes: minutes, lockEnd: end, at: date)
    }

    /// DeviceActivity interval for the re-lock route. Its start is usually in
    /// the past; only the end callback is used.
    public static func routeBounds(for plannedEnd: Date) -> (start: Date, end: Date) {
        (plannedEnd.addingTimeInterval(-RuntimeBreakPolicy.deviceActivityMinimumInterval), plannedEnd)
    }

    /// Persists an unconfirmed break. It does not suspend anything until
    /// `confirmRoute` runs after the OS retained the re-lock route.
    @discardableResult
    public static func begin(
        _ document: inout RuntimeStoreDocument,
        minutes: Int,
        at date: Date,
        id: UUID = UUID()
    ) throws -> RuntimeBreakRecord {
        // Unconfirmed residue can only come from an interrupted start.
        document.breaks.removeAll { $0.isOpen && !$0.routeConfirmed }
        let eligibility = eligibility(document, minutes: minutes, at: date)
        guard eligibility == .available else { throw RuntimeBreakError.unavailable(eligibility) }
        guard openBreak(in: document) == nil else { throw RuntimeBreakError.unavailable(.alreadyOnBreak) }
        let current = RuntimeCallbackDecision.currentAggregate(document, at: date)
        guard let end = current.map(\.end).max(),
              let planned = plannedEnd(minutes: minutes, lockEnd: end, at: date) else {
            throw RuntimeBreakError.unavailable(.noActiveLock)
        }
        let record = RuntimeBreakRecord(
            id: id,
            sessionIDs: Set(current.map(\.id)),
            startedAt: date,
            plannedEnd: planned
        )
        document.breaks.append(record)
        pruneHistory(&document)
        return record
    }

    public static func confirmRoute(_ document: inout RuntimeStoreDocument, breakID: UUID) throws {
        guard let index = document.breaks.lastIndex(where: { $0.id == breakID && $0.isOpen }) else {
            throw RuntimeBreakError.unknownBreak
        }
        document.breaks[index].routeConfirmed = true
    }

    /// Removes a break whose re-lock route was never confirmed. Policy was
    /// never cleared for it, so it is not history and uses no allowance.
    @discardableResult
    public static func rollBack(_ document: inout RuntimeStoreDocument, breakID: UUID) -> Bool {
        let before = document.breaks.count
        document.breaks.removeAll { $0.id == breakID && $0.isOpen && !$0.routeConfirmed }
        return document.breaks.count != before
    }

    /// Closes the open break. An unconfirmed open record is removed instead.
    @discardableResult
    public static func end(
        _ document: inout RuntimeStoreDocument,
        reason: RuntimeBreakEndReason,
        at date: Date
    ) -> RuntimeBreakRecord? {
        guard let index = document.breaks.lastIndex(where: { $0.isOpen }) else { return nil }
        guard document.breaks[index].routeConfirmed else {
            document.breaks.remove(at: index)
            return nil
        }
        document.breaks[index].endedAt = date
        document.breaks[index].endReason = reason
        return document.breaks[index]
    }

    /// Closes a confirmed open break that no longer suspends enforcement and
    /// removes unconfirmed residue. Called from natural-expiry processing, so
    /// every app and monitor transaction converges on the same history.
    @discardableResult
    public static func normalize(_ document: inout RuntimeStoreDocument, at date: Date) -> Bool {
        var changed = false
        let before = document.breaks.count
        document.breaks.removeAll { $0.isOpen && !$0.routeConfirmed }
        if document.breaks.count != before { changed = true }

        if let open = openBreak(in: document), date.timeIntervalSinceReferenceDate.isFinite {
            let current = Set(RuntimeCallbackDecision.currentAggregate(document, at: date).map(\.id))
            let reason: RuntimeBreakEndReason?
            if date >= open.plannedEnd {
                reason = .expired
            } else if current.isDisjoint(with: open.sessionIDs) {
                reason = .lockEnded
            } else if !current.isSubset(of: open.sessionIDs) {
                reason = .newLock
            } else {
                reason = nil
            }
            if let reason {
                end(&document, reason: reason, at: date)
                changed = true
            }
        }
        if pruneHistory(&document) { changed = true }
        return changed
    }

    @discardableResult
    static func pruneHistory(_ document: inout RuntimeStoreDocument) -> Bool {
        let closed = document.breaks.filter { !$0.isOpen }
        guard closed.count > RuntimeBreakPolicy.historyLimit else { return false }
        let removeIDs = Set(closed.prefix(closed.count - RuntimeBreakPolicy.historyLimit).map(\.id))
        document.breaks.removeAll { removeIDs.contains($0.id) }
        return true
    }
}
