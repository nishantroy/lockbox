# Temporary break ("Take a break")

Status: source implementation with host unit tests and a simulator compile, first written on build 15 and ported onto build 28 (2026-12-22; see [Build 28 port](#build-28-port-2026-12-22)). **Not device-validated.** A simulator build does not exercise Screen Time enforcement or DeviceActivity callbacks. Nothing below has been observed on a phone yet.

## What it does

During an active committed lock (manual focus, bedtime-now, or scheduled bedtime) the owner can take a 5, 10 or 15 minute break. The break suspends this app's named Managed Settings store (`phone-lockbox`) and re-applies the lock's frozen policy automatically at the break end.

- At most 3 breaks per lock. Breaks count against the current lock's session IDs; a new lock starts with a fresh allowance. A break whose OS route never registered does not count.
- Sessions are never released, ended or extended. Break time is not added back.
- If the break would outlast the lock, its end is capped at the lock end and the lock's own natural end wins.
- Not available while a recovery request is pending, during the developer prototype test, with legacy cleanup outstanding, with no active lock, or when the lock ends in under a minute.
- Recovery requests remain available during a break. A confirmed recovery, developer unlock or friend release releases the lock, closes the break (`released`) and stops its route.
- **Resume now** ends the break early: the policy is re-applied first, then the route is stopped.
- Starting a different lock during a break (for example scheduled bedtime beginning during a focus-lock break) re-applies enforcement at once; a break never covers a session that started after it (`newLock`).
- `hasActiveLock` stays true during a break; the UI shows an "on break" state (`isOnBreak`, `activeBreakEnd`).

Constants live in `RuntimeBreakPolicy` (`Shared/RuntimeBreak.swift`).

## Ordering

`ScreenTimeCoordinator.startBreak(minutes:)` holds the shared store lock for the whole sequence:

1. Persist an *unconfirmed* break record. It suspends nothing.
2. Register the non-repeating DeviceActivity schedule `com.phone-lockbox.break` and verify the OS retained it with the exact bounds (`activities` and `schedule(for:)`).
3. Mark the record `routeConfirmed`, commit.
4. Only then clear the named store.

If step 2 throws or verification fails, the record is removed, any break registration is stopped, a `registrationFailed` diagnostic is recorded and the user sees "Break not started. Your lock is still on." Policy is never cleared without a registered re-lock route.

A crash between steps 1 and 3 leaves an unconfirmed record. Normalization removes it on the next app or monitor transaction, and the app stops any break registration that no open break owns.

## How every apply path respects the break

Both Managed Settings adapters (`ScreenTimeCoordinator.applyEffectivePolicy` and `MonitorExtension.applyEffectivePolicy`) check `RuntimeBreakDecision.suspendsEnforcement` first. When it is true they clear the store instead of applying. Every apply path goes through these two functions: monitor scheduled/manual start and end callbacks, app `reconcileRuntime`, `startFiniteManualSession`, recovery, friend release, developer unlock, `stopSchedule` and resume. So no path re-applies the policy mid-break.

`suspendsEnforcement` is true only when all of these hold:

- An open break exists with a confirmed route.
- The current time is before its planned end.
- Every current enforcement session belongs to the break.

At or after the planned end it returns false, so any callback or foreground reconciliation after the break end re-locks, even if the break's own callback never arrives.

Only the break code stops the `com.phone-lockbox.break` activity: start (stale route), rollback, resume, the break end callback, app reconciliation when no open break owns it, recovery/developer unlock/friend release, and emergency reset. Existing code only ever stops the bedtime and manual activity names.

## The 15-minute interval trick

DeviceActivity rejects intervals shorter than 15 minutes (`MonitoringError.intervalTooShort`). The re-lock route is therefore registered as `intervalStart = breakEnd − 16 min` (one minute of margin over the minimum), `intervalEnd = breakEnd`, `repeats: false`, with second-precision year–second components. For a 5–15 minute break the start is in the past. Only `intervalDidEnd` is used. `intervalDidStart`, which iOS will probably deliver straight away, is ignored.

SDK check: Xcode 27.3, iPhoneOS 27.3 SDK, `DeviceActivity.swiftinterface`. The interface has no doc comments. It exposes `DeviceActivitySchedule(intervalStart:intervalEnd:repeats:warningTime:)`, `DeviceActivityCenter.startMonitoring(_:during:events:)` and `stopMonitoring(_:)`, plus `MonitoringError` cases `excessiveActivities`, `intervalTooLong`, `intervalTooShort`, `invalidDateComponents` and `unauthorized`. Nothing in the interface forbids a past `intervalStart`, and nothing confirms that one works. The existing manual route already registers with a start a few milliseconds in the past. Whether a start 0–10 minutes in the past is accepted, and whether `intervalDidEnd` then fires at `intervalEnd`, **must be confirmed on device**.

## Re-lock paths and honest limits

1. **Monitor `intervalDidEnd` for `com.phone-lockbox.break`** (primary; main app may be closed). It closes the break (`expired`), replays the current aggregate (re-applies if the lock is still effective, clears if it has ended) and stops the route. An end callback that arrives early is ignored only when the current break's exact route is still registered (a late delivery from a stopped generation). Otherwise it is authoritative and re-locks early, which is the safe failure.
2. **App reconciliation** on launch/foreground/any action: closes an expired break and re-applies. If the open break's OS route is missing or mismatched, the break ends (`routeLost`) and enforcement resumes immediately.
3. **In-process timer** while the app is alive: reconciles 0.5 s after the planned end.

Apple documents DeviceActivity callbacks as device-use-dependent; delivery can be late, especially while the phone is idle or locked. A late callback means the break lasts longer than planned until the callback or the next app foreground. This is accepted but must be measured. It is not a guarantee of on-time re-lock.

Other limits:

- If DeviceActivity silently drops the route after accepting it, the phone stays unlocked until the next app foreground (which detects `routeLost`) or the lock's own end. The lock's own end route is unaffected.
- `stopMonitoring` may or may not trigger `intervalDidEnd` on current iOS. Either outcome converges: the callback replays the current aggregate.
- Clock or time-zone changes during a break can make the registered components mismatch, so app reconciliation ends the break early (`routeLost`). That is the conservative outcome.
- The Live Activity is not break-aware and keeps showing the lock during a break (see the build 28 port notes for why).

## Persistence and history

`RuntimeStoreDocument.breaks: [RuntimeBreakRecord]` holds at most one open break plus closed history, pruned to the 32 most recent (hard validation cap 64). Each record has:

- `id`
- `sessionIDs`
- `startedAt`
- `plannedEnd`
- `routeConfirmed`
- `endedAt`
- `endReason`: `expired`, `resumed`, `released`, `lockEnded`, `newLock` or `routeLost`

The field decodes with `decodeIfPresent`, so earlier documents decode with no breaks. The schema version is unchanged (2). Validation rejects:

- more than one open break
- duplicate IDs
- non-finite dates
- a planned end at or before the start, or more than 15 minutes after it
- a half-closed record (`endedAt` without `endReason`, or the reverse)
- a closed record that was never confirmed

Diagnostics reuse the existing `RuntimeOperation` cases with "Break …" detail text, so an older build can still decode a newer diagnostics array. History is intended to feed the partner accountability surface later.

## Coordinator API

`activeBreakEnd`, `isOnBreak`, `breaksRemaining`, `canStartBreak`, `breakUnavailableReason`, `currentLockBreaks`, `breakProposedEnd(minutes:at:)`, `static breakDurationChoices`, `startBreak(minutes:)`, `resumeFromBreak()`. UI: `PhoneLockbox/Views/BreakSheet.swift` holds `BreakSheet`, `TakeBreakRow` (opens the sheet; disabled with the reason when no break can start; hidden on a break) and `BreakStatusCard` ("On a break", the re-lock time, **Lock again now**). `ActiveLockView` in `LockboxTabView.swift` shows the card and row directly under the lock circle.

## Device QA still needed

Use a bounded manual lock and keep the developer cleanup route available. Do not run this during a scheduled-release QA interval.

1. Start a 5-minute break during a 30-minute manual lock. Confirm apps unlock, the diagnostics show the route retained, and `activities` lists `com.phone-lockbox.break`.
2. Force-quit the app and leave the phone idle. Record when re-lock actually happens compared with the planned end (several runs, screen on and off).
3. Repeat with scheduled bedtime and bedtime-now.
4. Resume now: immediate re-lock and the route is removed.
5. Cap: a 15-minute break with about 7 minutes of lock left. Apps stay unlocked at the lock end and the lock ends normally.
6. Limit: a fourth break is refused, and the next lock gets 3 again.
7. Recovery request during a break. Confirm the request, then check that the break is closed and the route stopped.
8. Reboot during a break. Record re-lock behaviour.
9. Registration failure path: for example, exhaust activities if practical. Check that no unlock occurs and the error is shown.
10. Confirm whether `stopMonitoring` triggers `intervalDidEnd` on the test OS.

## Review follow-ups (2026-12-19)

An independent read-only review found no way for a break to start without a verified re-lock route. Changes made from it:

- **Early end callback tolerance raised from 2 s to 120 s.** A one-shot route fires its end once. Previously a genuine end callback arriving more than 2 s early, with the route still registered, was treated as stale and ignored. That left the phone unlocked until the app was opened or the lock ended. Now any end callback within 2 minutes of the planned end re-locks; re-locking slightly early is the safe failure.
- **Interval widened to 16 minutes**, so iOS rounding at the 15-minute minimum can't reject every break.
- **Error wording:** if saving fails after the route was confirmed, the message now says the break started and will re-lock, instead of "Break not started."

Still open, and needing device QA:

- **Time-zone change mid-break:** route components carry no time zone. This is shared with manual locks, and the app fixes it on next open.
- **Failed re-apply:** a re-apply that throws after the break closes leaves the shield cleared.
- **Store lock timeout:** monitor callbacks are dropped after the store lock's 0.5 s timeout. This is pre-existing.
- **Callback timing:** record actual `intervalDidEnd` times against `plannedEnd`. "Stale break intervalDidEnd" must never appear for a genuine end.

## Build 28 port (2026-12-22)

The feature was written against build 15 and ported onto build 28 (redesign, companion pairing, friend release, quick actions, wind-down, Live Activity). Semantics are unchanged; the review follow-ups above are kept. How each build 28 path interacts with a break:

- **Recovery.** Requesting recovery during a break is allowed and leaves the break running. New breaks are refused while a request is pending. A confirmed recovery goes through `RuntimeLifecycle.release`, which closes the break (`released`); the coordinator then stops the break route.
- **Friend release** (developer-gated R5). Also goes through `RuntimeLifecycle.release`, so the break closes (`released`) and `applyFriendRelease` stops the break route after a committed release. A break is not a release: the session stays in `enforcementSessions`, so the active-set ID a friend approves, `prepareFriendRelease` and `friendReleaseSessionState` are unchanged by a break. If the friend releases one of several sessions the break covered, the break still closes and the remaining sessions are enforced again at once (conservative; the used break still counts against them).
- **Developer unlock.** Releases through `RuntimeLifecycle.release`; break closes and its route stops.
- **Emergency reset.** Stops the break activity with the others, resets the document (no breaks) and cancels the in-process expiry timer.
- **Natural end.** A break end is capped at the lock end, so a break never extends a lock. `expireNaturalSessions` normalizes the break (`expired` or `lockEnded`), and the break route's own end coincides with or precedes the lock end.
- **Quick actions.** Navigation-only; they never touch a break. A focus quick action that starts a new lock during a break makes the new session uncovered, so enforcement resumes at once and the break closes (`newLock`).
- **Wind-down.** Notification scheduling only; unaffected.
- **Live Activity.** Not break-aware, and left that way on purpose. The activity is only updated when the app is in the foreground, and the break usually ends in the background via the monitor. An "On a break" state would then keep claiming the apps are open after the re-lock, which is a worse failure than briefly showing "Locked" during a break. Making it break-aware needs a stale date at the break end or a monitor-side update.
- **Active-lock screen.** The header and circle still say "Locked until …" during a break; `BreakStatusCard` right below them says the apps are open and when they lock again.
- **Design fixture.** `-LockboxDesignFixture onBreak` shows a focus lock with a 10-minute break 3 minutes in. In any fixture, **Take a break** and **Lock again now** change only the in-memory document.

New host tests cover friend release during a break (active-set binding unchanged, break closed, policy cleared), friend release of one of two covered sessions, and natural end with a capped break.

## Build 28 review follow-ups (2026-12-22)

Independent read-only review of the build 28 port found no path that suspends enforcement without a verified OS re-lock route. Fixed after review:

- **Clock set back:** `activeBreak` now also requires `date >= startedAt - 120 s` (`RuntimeBreakPolicy.clockRollbackTolerance`), so setting the clock back cannot stretch a break; enforcement resumes instead. Test: `testClockSetBackBeforeBreakStartEndsSuspension`.
- **App-side expiry order:** `reconcileBreakRoute` re-applies the policy before stopping the break route, matching `resumeFromBreak`. If the apply throws, the route stays registered and its end callback re-applies.
- **Start error copy:** `routeConfirmed` is set only after the confirmation commit succeeds, so a failed save reports "Break not started".

Still open (unchanged): a monitor `intervalDidEnd` that loses the 0.5 s store lock is dropped and the phone stays open until the next foreground or lock end; `startBreak`/`reconcileBreakRoute` call DeviceActivity APIs while holding the store lock, which makes that more likely; a failed policy re-apply after a break closes leaves apps open; time-zone changes; coordinator and monitor sequencing has no automated tests (the runtime tests cover the pure decision and lifecycle functions only). Device QA below is still required.

## Build 29 owner check (2026-12-22)

Build 29 (`8742353`) was installed on the owner's iPhone 15 Pro over Wi‑Fi with `devicectl`. The owner reviewed it on the device and approved it ("looks good"). The owner did not report results for each item of the break checklist, so the timing items (re-lock with Lockbox closed, the break capped at lock end, the break surviving a force-quit) are not recorded as passed. Claude work in this slice ran on Claude Opus 5.5 (builder and independent reviewer), not Luna/Terra or the Sonnet/Opus split in `AGENTS.md`.

## UX review gate (2026-12-22)

An independent UX review was run by a Claude Opus 5.5 subagent that did not write the code. It looked at 21 simulator screenshots of the design fixtures plus the changed SwiftUI source. The pairing UI suite was not run because this Mac mini has no Docker/Postgres for the local relay, and this slice does not touch pairing. App unit tests passed: 138 run, 7 skipped.

Fixed before push:
- The "break unavailable" copy and the lock-start error no longer point to a "Cancel" button that was removed. They now name Keep my lock.
- The Recovery page now shows "Recovery ready" once you can confirm, so it matches Home and no longer shows a "You can confirm at" time that has passed.
- When Screen Time access is off, the break reason says how to turn it back on.
- The break help text is shorter.
- The break status card no longer repeats the hero's re-lock time.
- VoiceOver reads the break lengths as "minutes".
- The Developer page no longer has a duplicate header.
- The name field's placeholder is now "e.g. Sam".

Deferred, owner's choice:
- On the active-lock screen, the recovery row sits under the tab bar until you scroll.
- Wind-down appears both inline in Settings and as its own page.
- The dev-only break reasons and "Start prototype test" being disabled give no explanation.
- The People invite button is disabled without saying why. This predates the slice.
- The Lock now sheet was not captured and is unreviewed.
