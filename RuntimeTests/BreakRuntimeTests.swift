import Foundation
import XCTest
@testable import PhoneLockboxRuntime

final class BreakRuntimeTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func policy() -> RuntimePolicySnapshot {
        RuntimePolicySnapshot(
            mode: .blockSelected,
            selectionSummary: RuntimeSelectionSummary(applicationCount: 1, categoryCount: 0, webDomainCount: 0),
            selectionData: Data([1])
        )
    }

    private func session(
        origin: RuntimeSessionOrigin = .scheduled,
        start: Date? = nil,
        duration: TimeInterval = 3_600
    ) -> RuntimeSession {
        let start = start ?? t0.addingTimeInterval(-600)
        return RuntimeSession(origin: origin, start: start, end: start.addingTimeInterval(duration), sourceRevision: 1, policy: policy())
    }

    /// A document with one live scheduled lock, as both adapters would see it.
    private func lockedDocument(duration: TimeInterval = 3_600) -> (RuntimeStoreDocument, RuntimeSession) {
        var document = RuntimeStoreDocument()
        let lock = session(duration: duration)
        document.sessions = [lock]
        return (document, lock)
    }

    /// Mirrors the adapter ordering: persist, (OS route accepted), confirm.
    private func startConfirmedBreak(_ document: inout RuntimeStoreDocument, minutes: Int, at date: Date) throws -> RuntimeBreakRecord {
        let record = try RuntimeBreakDecision.begin(&document, minutes: minutes, at: date)
        try RuntimeBreakDecision.confirmRoute(&document, breakID: record.id)
        return document.breaks.last!
    }

    // MARK: Suspension blocks re-apply

    func testConfirmedBreakSuspendsEveryApplyPathUntilPlannedEnd() throws {
        var (document, lock) = lockedDocument()
        let record = try startConfirmedBreak(&document, minutes: 10, at: t0)
        XCTAssertEqual(record.plannedEnd, t0.addingTimeInterval(600))
        XCTAssertEqual(record.sessionIDs, [lock.id])

        // Any adapter apply (callback replay, foreground reconcile) during the
        // break sees suspension while the lock itself stays committed.
        let mid = t0.addingTimeInterval(300)
        XCTAssertTrue(RuntimeBreakDecision.suspendsEnforcement(document, at: mid))
        XCTAssertEqual(RuntimeBreakDecision.activeBreak(in: document, at: mid)?.id, record.id)
        XCTAssertEqual(RuntimeCallbackDecision.currentAggregate(document, at: mid).map(\.id), [lock.id])
        XCTAssertEqual(RuntimeCallbackDecision.preparePolicyReconciliation(&document, at: mid), .apply)
        XCTAssertTrue(RuntimeBreakDecision.suspendsEnforcement(document, at: mid), "Callback reconciliation must not end the break")
        XCTAssertEqual(document.sessions[0].end, lock.end, "A break never changes the session end")
        XCTAssertEqual(document.sessions[0].state, .active)
        try document.validate()
    }

    func testClockSetBackBeforeBreakStartEndsSuspension() throws {
        var (document, _) = lockedDocument()
        _ = try startConfirmedBreak(&document, minutes: 10, at: t0)
        // Small corrections inside the tolerance keep the break.
        XCTAssertTrue(RuntimeBreakDecision.suspendsEnforcement(document, at: t0.addingTimeInterval(-60)))
        // Setting the clock back five minutes (the lock is still current)
        // must not stretch the break: enforcement resumes.
        XCTAssertFalse(RuntimeBreakDecision.suspendsEnforcement(document, at: t0.addingTimeInterval(-300)))
        XCTAssertFalse(RuntimeCallbackDecision.currentAggregate(document, at: t0.addingTimeInterval(-300)).isEmpty)
    }

    func testUnconfirmedBreakNeverSuspends() throws {
        var (document, _) = lockedDocument()
        let record = try RuntimeBreakDecision.begin(&document, minutes: 5, at: t0)
        XCTAssertFalse(record.routeConfirmed)
        XCTAssertFalse(RuntimeBreakDecision.suspendsEnforcement(document, at: t0.addingTimeInterval(1)))
        try document.validate()
    }

    // MARK: Expiry re-applies

    func testExpiryReappliesAndRecordsHistory() throws {
        var (document, lock) = lockedDocument()
        let record = try startConfirmedBreak(&document, minutes: 5, at: t0)
        XCTAssertFalse(RuntimeBreakDecision.suspendsEnforcement(document, at: record.plannedEnd), "At the planned end every apply path re-locks")

        let late = record.plannedEnd.addingTimeInterval(90) // late callback
        XCTAssertEqual(RuntimeCallbackDecision.preparePolicyReconciliation(&document, at: late), .apply)
        let closed = try XCTUnwrap(document.breaks.first { $0.id == record.id })
        XCTAssertEqual(closed.endReason, .expired)
        XCTAssertEqual(closed.endedAt, late)
        XCTAssertNil(RuntimeBreakDecision.openBreak(in: document))
        XCTAssertEqual(RuntimeCallbackDecision.currentAggregate(document, at: late).map(\.id), [lock.id])
        try document.validate()
    }

    func testResumeEndsBreakAndReappliesImmediately() throws {
        var (document, _) = lockedDocument()
        let record = try startConfirmedBreak(&document, minutes: 15, at: t0)
        let resumeAt = t0.addingTimeInterval(120)
        let closed = RuntimeBreakDecision.end(&document, reason: .resumed, at: resumeAt)
        XCTAssertEqual(closed?.id, record.id)
        XCTAssertEqual(closed?.endReason, .resumed)
        XCTAssertFalse(RuntimeBreakDecision.suspendsEnforcement(document, at: resumeAt))
        XCTAssertEqual(RuntimeCallbackDecision.preparePolicyReconciliation(&document, at: resumeAt), .apply)
        XCTAssertEqual(RuntimeBreakDecision.breaksRemaining(in: document, at: resumeAt), 2, "A resumed break still counts")
    }

    // MARK: Cap at lock end

    func testBreakIsCappedAtLockEndAndNaturalEndWins() throws {
        var (document, lock) = lockedDocument(duration: 600 + 420) // lock ends at t0 + 7 min
        let record = try startConfirmedBreak(&document, minutes: 15, at: t0)
        XCTAssertEqual(record.plannedEnd, lock.end)
        XCTAssertEqual(RuntimeBreakDecision.proposedEnd(document, minutes: 15, at: t0), lock.end)

        XCTAssertEqual(RuntimeCallbackDecision.preparePolicyReconciliation(&document, at: lock.end), .clear)
        XCTAssertEqual(document.sessions[0].state, .expired)
        XCTAssertEqual(document.sessions[0].end, lock.end)
        XCTAssertEqual(document.breaks.last?.endReason, .expired)
        try document.validate()
    }

    func testLockEndingWithinAMinuteIsNotEligible() throws {
        var (document, lock) = lockedDocument()
        let now = lock.end.addingTimeInterval(-30)
        XCTAssertEqual(RuntimeBreakDecision.eligibility(document, minutes: 5, at: now), .lockEndingSoon)
        XCTAssertThrowsError(try RuntimeBreakDecision.begin(&document, minutes: 5, at: now))
    }

    // MARK: Limit of three

    func testLimitOfThreeBreaksPerLockAndNewLockStartsFresh() throws {
        var (document, lock) = lockedDocument(duration: 4 * 3_600)
        var now = t0
        for expectedRemaining in [2, 1, 0] {
            let record = try startConfirmedBreak(&document, minutes: 5, at: now)
            now = record.plannedEnd.addingTimeInterval(60)
            _ = RuntimeLifecycle.expireNaturalSessions(&document, at: now)
            XCTAssertEqual(RuntimeBreakDecision.breaksRemaining(in: document, at: now), expectedRemaining)
        }
        XCTAssertEqual(RuntimeBreakDecision.eligibility(document, minutes: 5, at: now), .limitReached)
        XCTAssertThrowsError(try RuntimeBreakDecision.begin(&document, minutes: 5, at: now)) { error in
            XCTAssertEqual(error as? RuntimeBreakError, .unavailable(.limitReached))
        }

        // The next lock (new session IDs) gets a fresh allowance.
        let afterLock = lock.end.addingTimeInterval(60)
        _ = RuntimeLifecycle.expireNaturalSessions(&document, at: afterLock)
        document.sessions.append(session(origin: .manual, start: afterLock, duration: 3_600))
        document.manualRegistrationActive = true
        XCTAssertEqual(RuntimeBreakDecision.breaksRemaining(in: document, at: afterLock), 3)
        XCTAssertEqual(RuntimeBreakDecision.eligibility(document, minutes: 5, at: afterLock), .available)
        XCTAssertEqual(document.breaks.count, 3, "History is retained after the lock ends")
        try document.validate()
    }

    // MARK: Rollback

    func testRouteRegistrationFailureRollsBackWithoutUsingAllowance() throws {
        var (document, _) = lockedDocument()
        let before = document
        let record = try RuntimeBreakDecision.begin(&document, minutes: 10, at: t0)
        // OS registration failed: never confirmed, so policy was never cleared.
        XCTAssertFalse(RuntimeBreakDecision.suspendsEnforcement(document, at: t0))
        XCTAssertTrue(RuntimeBreakDecision.rollBack(&document, breakID: record.id))
        XCTAssertEqual(document, before)
        XCTAssertEqual(RuntimeBreakDecision.breaksRemaining(in: document, at: t0), 3)
        XCTAssertEqual(RuntimeBreakDecision.eligibility(document, minutes: 10, at: t0), .available)
    }

    func testCrashResidueFromInterruptedStartIsRemovedByNormalization() throws {
        var (document, _) = lockedDocument()
        _ = try RuntimeBreakDecision.begin(&document, minutes: 10, at: t0)
        // Relaunch/callback after a crash between persist and confirm.
        XCTAssertTrue(RuntimeLifecycle.expireNaturalSessions(&document, at: t0.addingTimeInterval(5)))
        XCTAssertTrue(document.breaks.isEmpty)
        XCTAssertEqual(RuntimeCallbackDecision.desiredPolicyIntent(document, at: t0.addingTimeInterval(5)), .apply)
    }

    func testConfirmedRouteCannotBeRolledBack() throws {
        var (document, _) = lockedDocument()
        let record = try startConfirmedBreak(&document, minutes: 10, at: t0)
        XCTAssertFalse(RuntimeBreakDecision.rollBack(&document, breakID: record.id))
        XCTAssertTrue(RuntimeBreakDecision.suspendsEnforcement(document, at: t0))
    }

    // MARK: Eligibility and lifecycle interactions

    func testEligibilityRules() throws {
        let empty = RuntimeStoreDocument()
        XCTAssertEqual(RuntimeBreakDecision.eligibility(empty, minutes: 5, at: t0), .noActiveLock)

        var (document, lock) = lockedDocument()
        XCTAssertEqual(RuntimeBreakDecision.eligibility(document, minutes: 7, at: t0), .invalidDuration)
        XCTAssertEqual(RuntimeBreakDecision.eligibility(document, minutes: nil, at: t0), .available)

        var recovering = document
        recovering.recoveryCommitment = try RecoveryCommitment(sessionIDs: [lock.id], requestedAt: t0)
        recovering.sessions[0].state = .recoveryPending
        XCTAssertEqual(RuntimeBreakDecision.eligibility(recovering, minutes: 5, at: t0), .recoveryPending)

        var prototype = RuntimeStoreDocument()
        prototype.activeOwner = .prototypeTest
        prototype.testLockActive = true
        XCTAssertEqual(RuntimeBreakDecision.eligibility(prototype, minutes: 5, at: t0), .developerTest)

        _ = try startConfirmedBreak(&document, minutes: 5, at: t0)
        XCTAssertEqual(RuntimeBreakDecision.eligibility(document, minutes: 5, at: t0.addingTimeInterval(10)), .alreadyOnBreak)
    }

    func testRecoveryDuringBreakIsAllowedAndConfirmedReleaseClosesBreak() throws {
        var (document, lock) = lockedDocument()
        _ = try startConfirmedBreak(&document, minutes: 15, at: t0)
        // Requesting recovery does not end the break.
        document.recoveryCommitment = try RecoveryCommitment(sessionIDs: [lock.id], requestedAt: t0.addingTimeInterval(60))
        document.sessions[0].state = .recoveryPending
        XCTAssertTrue(RuntimeBreakDecision.suspendsEnforcement(document, at: t0.addingTimeInterval(120)))
        try document.validate()

        // A confirmed release ends the break with an explicit reason.
        try RuntimeLifecycle.release(&document, sessionIDs: [lock.id], at: t0.addingTimeInterval(200))
        document.recoveryCommitment = nil
        XCTAssertNil(RuntimeBreakDecision.openBreak(in: document))
        XCTAssertEqual(document.breaks.last?.endReason, .released)
        XCTAssertEqual(RuntimeCallbackDecision.desiredPolicyIntent(document, at: t0.addingTimeInterval(200)), .clear)
        try document.validate()
    }

    func testNewLockDuringBreakResumesEnforcement() throws {
        var (document, _) = lockedDocument()
        _ = try startConfirmedBreak(&document, minutes: 15, at: t0)
        let now = t0.addingTimeInterval(60)
        document.sessions.append(session(origin: .manual, start: now, duration: 1_800))
        document.manualRegistrationActive = true
        XCTAssertFalse(RuntimeBreakDecision.suspendsEnforcement(document, at: now), "A break never covers a lock that started after it")
        XCTAssertTrue(RuntimeLifecycle.expireNaturalSessions(&document, at: now))
        XCTAssertEqual(document.breaks.last?.endReason, .newLock)
        try document.validate()
    }

    // MARK: Build 28 interactions (friend release, natural end)

    private func friendIntent(sessionID: UUID, activeSetID: String, useID: String = "use-1") -> RuntimeFriendReleaseIntent {
        RuntimeFriendReleaseIntent(
            sessionID: sessionID,
            activeSetID: activeSetID,
            requestID: "req-1",
            approvalID: "appr-1",
            useID: useID,
            approverIdentityID: "friend-1",
            createdAt: t0
        )
    }

    func testFriendReleaseDuringBreakClosesBreakAndBindsToTheSameActiveSet() throws {
        var (document, lock) = lockedDocument()
        let activeSetBefore = RuntimeActiveSet.id(for: RuntimeSessionDecision.enforcementSessions(in: document, at: t0).map(\.id))
        _ = try startConfirmedBreak(&document, minutes: 15, at: t0)
        let now = t0.addingTimeInterval(120)

        // A break is not a release: the lock stays enforcing for companion
        // binding purposes and the active-set ID is unchanged.
        let enforcing = RuntimeSessionDecision.enforcementSessions(in: document, at: now).map(\.id)
        XCTAssertEqual(enforcing, [lock.id])
        XCTAssertEqual(RuntimeActiveSet.id(for: enforcing), activeSetBefore)

        let prepared = RuntimeLifecycle.prepareFriendRelease(&document, intent: friendIntent(sessionID: lock.id, activeSetID: activeSetBefore), at: now)
        XCTAssertEqual(prepared, .recorded)
        XCTAssertTrue(RuntimeBreakDecision.suspendsEnforcement(document, at: now), "Preparing a friend release leaves the break running")
        try document.validate()

        let applied = RuntimeLifecycle.applyFriendRelease(&document, useID: "use-1", at: now.addingTimeInterval(5))
        guard case .released(let releasedID, let remaining, let effect) = applied else {
            return XCTFail("Expected a release, got \(applied)")
        }
        XCTAssertEqual(releasedID, lock.id)
        XCTAssertTrue(remaining.isEmpty)
        XCTAssertEqual(effect.policyIntent, .clear)
        XCTAssertNil(RuntimeBreakDecision.openBreak(in: document))
        XCTAssertEqual(document.breaks.last?.endReason, .released)
        XCTAssertEqual(document.releasedOccurrences.first?.cause, .friendApproval)
        try document.validate()
    }

    func testFriendReleaseOfOneCoveredSessionEndsBreakAndReappliesTheRest() throws {
        var document = RuntimeStoreDocument()
        let first = session(duration: 3_600)
        let second = session(start: t0.addingTimeInterval(-300), duration: 7_200)
        document.sessions = [first, second]
        _ = try startConfirmedBreak(&document, minutes: 10, at: t0)
        XCTAssertEqual(document.breaks.last?.sessionIDs, [first.id, second.id])

        let now = t0.addingTimeInterval(60)
        let setID = RuntimeActiveSet.id(for: RuntimeSessionDecision.enforcementSessions(in: document, at: now).map(\.id))
        XCTAssertEqual(RuntimeLifecycle.prepareFriendRelease(&document, intent: friendIntent(sessionID: first.id, activeSetID: setID), at: now), .recorded)
        guard case .released(_, let remaining, let effect) = RuntimeLifecycle.applyFriendRelease(&document, useID: "use-1", at: now) else {
            return XCTFail("Expected a release")
        }
        XCTAssertEqual(remaining, [second.id])
        XCTAssertEqual(effect.policyIntent, .apply)
        // The break belonged to the lock the friend just changed; the rest of
        // the lock is enforced again rather than left unlocked.
        XCTAssertEqual(document.breaks.last?.endReason, .released)
        XCTAssertFalse(RuntimeBreakDecision.suspendsEnforcement(document, at: now))
        XCTAssertEqual(RuntimeBreakDecision.eligibility(document, minutes: 5, at: now), .available)
        XCTAssertEqual(RuntimeBreakDecision.breaksRemaining(in: document, at: now), 2, "The used break still counts for the remaining session")
        try document.validate()
    }

    func testBreakNeverExtendsTheLockAndNaturalEndClosesIt() throws {
        var (document, lock) = lockedDocument(duration: 900) // ends t0 + 300
        let record = try startConfirmedBreak(&document, minutes: 15, at: t0)
        XCTAssertEqual(record.plannedEnd, lock.end, "Capped at the lock end")
        XCTAssertTrue(RuntimeLifecycle.expireNaturalSessions(&document, at: lock.end))
        XCTAssertEqual(document.sessions[0].state, .expired)
        XCTAssertEqual(document.sessions[0].end, lock.end)
        XCTAssertNil(RuntimeBreakDecision.openBreak(in: document))
        XCTAssertEqual(RuntimeCallbackDecision.desiredPolicyIntent(document, at: lock.end), .clear)
        XCTAssertEqual(RuntimeBreakDecision.eligibility(document, minutes: 5, at: lock.end), .noActiveLock)
        try document.validate()
    }

    // MARK: Route interval

    func testRouteIsASixteenMinuteIntervalEndingAtPlannedEnd() throws {
        let plannedEnd = t0.addingTimeInterval(300)
        let bounds = RuntimeBreakDecision.routeBounds(for: plannedEnd)
        XCTAssertEqual(bounds.end, plannedEnd)
        XCTAssertEqual(bounds.end.timeIntervalSince(bounds.start), RuntimeBreakPolicy.deviceActivityMinimumInterval)
        XCTAssertEqual(RuntimeBreakPolicy.deviceActivityMinimumInterval, 16 * 60, "One minute of margin over DeviceActivity's 15-minute minimum")
        XCTAssertEqual(RuntimeBreakPolicy.endCallbackTolerance, 120, "A genuine end callback up to two minutes early must re-lock")
        XCTAssertLessThan(bounds.start, t0, "The start is in the past for any break shorter than 15 minutes")

        let calendar = Calendar(identifier: .gregorian)
        let fields: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second]
        XCTAssertTrue(RuntimeScheduleDecision.manualRegistrationMatchesExact(
            start: bounds.start,
            end: bounds.end,
            intervalStart: calendar.dateComponents(fields, from: bounds.start),
            intervalEnd: calendar.dateComponents(fields, from: bounds.end),
            repeats: false,
            calendar: calendar
        ))
    }

    // MARK: Persistence

    func testOldDocumentWithoutBreaksDecodes() throws {
        var (document, _) = lockedDocument()
        document.recurringEnabledIntent = false
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(document)) as? [String: Any])
        XCTAssertNotNil(object.removeValue(forKey: "breaks"))
        let legacy = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(RuntimeStoreDocument.self, from: legacy)
        XCTAssertEqual(decoded.breaks, [])
        XCTAssertEqual(decoded.sessions, document.sessions)
    }

    func testBreakHistoryRoundTripsAndValidates() throws {
        var (document, _) = lockedDocument()
        let record = try startConfirmedBreak(&document, minutes: 10, at: t0)
        RuntimeBreakDecision.end(&document, reason: .resumed, at: t0.addingTimeInterval(30))
        _ = try startConfirmedBreak(&document, minutes: 5, at: t0.addingTimeInterval(60))
        let decoded = try JSONDecoder().decode(RuntimeStoreDocument.self, from: JSONEncoder().encode(document))
        XCTAssertEqual(decoded.breaks, document.breaks)
        XCTAssertEqual(decoded.breaks.first?.id, record.id)
    }

    func testValidationRejectsCorruptBreakState() throws {
        let (base, lock) = lockedDocument()
        let open = RuntimeBreakRecord(sessionIDs: [lock.id], startedAt: t0, plannedEnd: t0.addingTimeInterval(300), routeConfirmed: true)

        var twoOpen = base
        twoOpen.breaks = [open, RuntimeBreakRecord(sessionIDs: [lock.id], startedAt: t0, plannedEnd: t0.addingTimeInterval(300), routeConfirmed: true)]
        XCTAssertThrowsError(try twoOpen.validate())

        var tooLong = base
        tooLong.breaks = [RuntimeBreakRecord(sessionIDs: [lock.id], startedAt: t0, plannedEnd: t0.addingTimeInterval(3_600), routeConfirmed: true)]
        XCTAssertThrowsError(try tooLong.validate())

        var halfClosed = base
        halfClosed.breaks = [RuntimeBreakRecord(sessionIDs: [lock.id], startedAt: t0, plannedEnd: t0.addingTimeInterval(300), routeConfirmed: true, endedAt: t0)]
        XCTAssertThrowsError(try halfClosed.validate())

        var duplicate = base
        duplicate.breaks = [open, RuntimeBreakRecord(id: open.id, sessionIDs: [lock.id], startedAt: t0, plannedEnd: t0.addingTimeInterval(300), routeConfirmed: true, endedAt: t0, endReason: .expired)]
        XCTAssertThrowsError(try duplicate.validate())

        var valid = base
        valid.breaks = [open]
        XCTAssertNoThrow(try valid.validate())
    }

    func testHistoryIsBounded() throws {
        var (document, lock) = lockedDocument()
        for index in 0..<(RuntimeBreakPolicy.historyLimit + 5) {
            let start = t0.addingTimeInterval(TimeInterval(index))
            document.breaks.append(RuntimeBreakRecord(sessionIDs: [lock.id], startedAt: start, plannedEnd: start.addingTimeInterval(60), routeConfirmed: true, endedAt: start.addingTimeInterval(60), endReason: .expired))
        }
        RuntimeBreakDecision.normalize(&document, at: t0)
        XCTAssertEqual(document.breaks.count, RuntimeBreakPolicy.historyLimit)
        XCTAssertEqual(document.breaks.first?.startedAt, t0.addingTimeInterval(5), "Oldest records are pruned first")
        try document.validate()
    }
}
