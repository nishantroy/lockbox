# Partner accountability plan

Status: **approved by owner 2026-12-22** (decisions below). Replaces the build-15-era plan on the `design-pass-on-build15` branch. Builds on `docs/accountability-design.md`, which still governs privacy and consent. Read with `docs/r5-pairing-v3-plan.md`, `docs/r5-apns-plan.md` and `docs/companion-security.md`.

## Goal

The owner's partner installs Lockbox from TestFlight and pairs with the owner. From then on:

- **She answers requests.** When the owner asks to end a lock early, she gets a notification and approves or declines. An approval lets the owner end that one lock. She can never start, extend or watch a lock live.
- **She gets a digest.** It's a regular summary of how the owner's locks went: completed, ended early through recovery, ended with her approval, emergency resets, and breaks taken. It isn't a real-time feed.
- **Self-unlocks stay.** Recovery (a 15-minute wait, then confirm) and breaks (5, 10 or 15 minutes, up to 3 per lock) keep working with no network. They only show up in the digest.
- **The relay can't read it.** Digest contents and names are end-to-end encrypted between the two phones.

Owner decisions already made: partners only answer requests; self-unlocks stay; digest rather than real-time push; build it now.

## Where it stands (build 30)

Already built and deployed:

- **Pairing:** invite link, accept, done (`CompanionCoordinator`, People tab). It's the same app on both phones, and one phone can be both owner and partner.
- **Requests and approvals:** the owner taps Ask in People, the relay sends her a push, she approves or declines, and the owner sees the answer. The relay is live on Vercel with Neon and APNs, and the smoke test passes 26/26.
- **Ending a lock from an approval:** built carefully (fresh re-check, durable intent, one-time `use`, natural end wins), but **off by default behind a Developer toggle** and never tested on a device.

Missing:

- **No digest of any kind.** Nothing about recoveries, breaks or resets leaves the phone. The `weeklySharedSummaries` scope is reserved but unused.
- **No end-to-end encryption.** The relay stores names, exact lock start and end times, request timestamps and decisions in readable form. Push banners carry names.
- **Developer tools ship in TestFlight builds.** `DeveloperSettingsView` isn't DEBUG-only, so Developer unlock (an unlogged bypass) is one tap away on the TestFlight build. That defeats accountability.
- **Push environment in TestFlight is unverified.** The entitlement hard-codes `aps-environment = development` (review P3-4). Export signing normally rewrites it to production, but nobody has checked.
- **The app never sends `cancel` or `natural_end`.** Requests just expire.
- **`docs/roadmap.md` is stale** (last updated 2026-09-26).

## Phases

Each phase is one TestFlight build that the owner tests on device before the next phase starts.

### Phase 0: make TestFlight honest (small, next build)

1. **Hide Developer tools in Release builds** (`#if DEBUG` around the Settings row and the page). Xcode installs keep them.
   - **Emergency reset** must stay reachable, because `AGENTS.md` requires a safe cleanup route. It moves to the Safety section, and from Phase 2 it's counted in the digest. *(Owner decision 1.)*
2. **Verify the push environment.** Install from TestFlight, pair with a second device, and check that a request push arrives. If it doesn't, set the entitlement per configuration.
3. **Ship the leftover build 29 QA items** (break timing on device) with this build.

**Progress (items 1 only; builder: Claude Sonnet).** The Developer row, `DeveloperSettingsView` and `DeveloperToolsSection` in `SettingsView.swift` are now `#if DEBUG`, so Release/TestFlight builds have no design gallery, friend-approval toggle, relay editor, anchor reset, prototype test, Developer unlock or diagnostics. Coordinator logic is untouched. "Emergency reset" (same confirmation and `coordinator.emergencyReset()` call) moved into the Settings Safety card; it stops monitoring, clears Lockbox's named Managed Settings and its saved lock/setup. The "shown in your weekly summary" line waits for Phase 2. The friend-approval gate is unchanged (off and not toggleable in Release). Validation: `swift test` passes (74 XCTest, 0 failures); compile-only `xcodebuild build` succeeds for Debug and Release (iOS Simulator SDK); no simulator or UI tests run. Items 2 and 3 are not done.

**Phase 0 review (2026-12-22).** Code and UX reviews were run by separate Claude Opus agents that didn't write the code. Fixed:

- Release builds now clear and ignore the relay URL and friend-release gate saved by earlier builds' Developer page.
- Emergency reset is a plain red row instead of a filled button.
- The copy points to Recovery for ending a lock early. The dialog title and message are plain language.
- Accessibility hint and identifier added.

Known limitations in Release until Phase 1/2:

- Emergency reset is an instant bypass that isn't reported anywhere until the Phase 2 digest. The footnote must mention the summary when that ships.
- "Reset relay anchors" and "Discard pending friend release" have no Release UI. A relay rollback, or a stuck pending release, needs Emergency reset or a reinstall.
- Diagnostics aren't visible in TestFlight builds.

### Phase 1: make approvals real

1. **Turn friend release on in Release builds.** Remove the Developer toggle and the "prototype" badge. The owner still confirms with "End lock now", and the approval only ever ends that exact lock. Copy goes through the UX gate.
2. **Send `cancel`** when the owner withdraws a request, and **`natural_end`** when the lock ends on its own, so her inbox doesn't show stale requests.
3. **Run the device QA that was never done** with two phones:
   - ask, approve, end the lock;
   - decline;
   - the lock ends before she answers;
   - the app is killed mid-release;
   - one phone is offline.
4. **Update `docs/roadmap.md`** to reflect builds 22–30 and this plan.

### Phase 2: digest

1. **Owner-side outbox.** Record lifecycle events in the shared runtime store the moment they happen: lock completed, ended through recovery, ended through partner approval, emergency reset, break started (with its length), break ended early. Events record kind and time only, never app names or usage.
2. **Consent.** The owner turns on "Share a summary with ‹name›" per person, with an explicit confirmation. That's the informed confirmation `companion-security.md` requires. The partner accepts receiving it. Either side can turn it off, which stops future digests.
3. **Sending.** When a digest period ends, the owner's phone builds the summary and posts it to the relay as a signed (Phase 3: encrypted) operation the next time Lockbox runs. One generic push tells her a summary is ready.
   - iOS doesn't let the app send on a schedule reliably, so a summary can be late if the owner doesn't open Lockbox. Her view shows "covers ‹dates›" and "last updated", so a gap is visible rather than hidden.
4. **Her view.** On her People tab, under the owner's name: the latest summary, then a short history. It shows counts and plain sentences ("Locks: 6 completed, 1 ended early with recovery. Breaks: 4, 35 minutes total."), with no streaks, scores or shaming copy (`accountability-design.md`).
5. **Retention.** The relay keeps digests for 30 days (current retention). The partner's phone keeps the history locally.

### Phase 3: end-to-end encryption

1. **Encryption keys.** Add an X25519 key-agreement key to each identity, exchanged and signed during pairing. For an existing pairing, re-pairing is simplest, since there's only one pair.
2. **Encrypt the content.** Digest bodies and display names are sealed with CryptoKit (HPKE or X25519 + ChaChaPoly) to the other phone. Signatures still cover the ciphertext.
3. **Generic push banners.** Banners say "Lockbox: you have a new request" or "a summary is ready", and the app shows names after decrypting.
4. **What stays readable to the relay:** who's paired with whom, timestamps, and lock start and end times. The relay needs those to enforce expiry and one-time use, and they're the minimum it can work with.
5. **Export compliance.** Remove the `ITSAppUsesNonExemptEncryption = false` default in the same build, then answer App Store Connect's questions once (standard algorithms, mass-market). Decide about France before any App Store release (ANSSI declaration or exclude France). The Phase 3 PR records the guidance check from 2026-12-22.

Phases 2 and 3 can be combined into one build if the owner prefers. Then a digest never exists in readable form on the relay. *(Owner decision 4.)*

### Phase 4: partner onboarding

The owner's account work:

- Invite her under App Store Connect → Users and Access.
- Add her to the internal TestFlight group with automatic distribution on.

In-app:

- **First-run path for a partner.** Someone who opens Lockbox only to be a partner skips Screen Time setup and lands on "Open your invite link". `layout-v1-contract.md` already says companion-only use must not prompt for Screen Time.
- Pairing happens in person with the invite link (1-hour expiry, single use).

## Owner decisions (2026-12-22)

1. **Developer tools:** hidden in Release (TestFlight) builds. Emergency reset moves to Safety and is reported in the digest.
2. **Digest cadence:** weekly. Her view also shows "since last summary" on demand.
3. **Digest detail:** counts, plus the time of each early end (recovery, partner approval, emergency reset). Breaks are shown as a count and total minutes.
4. **Order:** Phases 2 and 3 ship together. A digest never exists in readable form on the relay.
5. **Request reason:** none (default; matches `accountability-design.md`).

## Delivery and gates

- **Who builds and reviews:** builders are isolated Sonnet worktree agents, each with a plan slice. Opus agents that didn't write the code do code review and the UX gate. All of it is recorded in each phase's QA notes.
- **Before each push:** `swift test`, relay `npm test` and typecheck, app unit tests, and screenshots from the simulator driver for the UX gate. The pairing UI suite needs Docker/Postgres on the Mac mini; install them before Phase 1, or run it on the relay's preview deployment.
- **Shipping:** each phase ships with `tools/testflight.sh`, and the owner and partner check it on device before the next phase.
