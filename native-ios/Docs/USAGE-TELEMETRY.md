# Usage telemetry

The app reports daily per-install counts of feature use to the ufobeer worker's
`POST /usage`. It is **off** in every build until the distribution configuration
switches it on. The worker repository's `plans/usage-telemetry.md` is the authority
for the event list, wire shape, session rule and client protocol.

## What is sent

One JSON batch per request; a flush sends up to 5 requests, continuing only after each 204:

| Field | Value |
|---|---|
| `install_id` | A random UUID created on this install's first recorded event |
| `batch_id` | A random UUID per frozen batch; the worker ignores a batch it has already recorded |
| `app_version` | `CFBundleShortVersionString` when the events were recorded |
| `ai_status` | `RecommendationCompatibility.current` when the events were recorded |
| `os_major` | The iOS major version |
| `events` | `[{name, count}]`, at most 500 per event per batch |

The batch has no timestamps, beer IDs, beer names, search text, member ID or card
number. The install ID is never derived from the member ID or the device. It
survives logout, account switch and **Reset App Data**. Only a reinstall replaces it.

The worker keeps each request's ID with the batch it recorded (`usage_batches`, 8 days) and
in its request log (`audit_log`), which also keeps the client IP for 30 days. So for about 8
days after a batch arrives, its install ID can be matched to an IP address. This is kept on
purpose, to trace a report end to end while debugging.

The 32 event names and their trigger points are in `Core/Usage.swift` (`UsageEvent`)
and `Core/AppModel.swift` (`recordUsage`). Each fires once per user action, never from
view lifecycle hooks, and never in preview sessions, with two exceptions:

- `session_started`, `session_tracked`, `session_with_checkin` and `session_with_suggestions`
  are derived by the recorder (below), not passed in by the app.
- `checkin_delivered`, `checkin_attempt_failed` and `checkin_needs_review` come from
  delivering a saved check-in, not from the tap that saved it.

A check-in records `checkin_queued`, `checkin_tracked` and, for a suggestion,
`checkin_from_suggestion` together, in one snapshot write, so a freeze can't split them.
Other events are recorded one call at a time; published suggestions, for example, record
`local_matching_used` and its fallback reason separately.

## Session flags

A session start counts `session_started` and `session_tracked` in one write.
`session_tracked` is the denominator for the flags: only builds that count flags send it.
The first `checkin_queued` of a tracked session also counts `session_with_checkin`, and the
first `suggestions_opened` counts `session_with_suggestions`, under the trigger's own
dimensions. The flags already earned are saved in the snapshot (`trackedFlags`).

- **Recorder order, approximately.** A flag goes to the session stored when the recorder
  handles the trigger. A check-in that reaches the recorder after a 3-hour return but before
  that return's activation counts against the previous session. This is at most one flag of
  each kind per session boundary, and the report can't show it.
- **Untracked sessions.** The session in progress when this build is installed, and any
  session whose snapshot an older build rewrote, earns no flag until the next session start.
  Flags are undercounted, never counted twice.

## Check-in outcomes

`checkIn` saves `"outcomeTracked": "true"` in the operation's payload and counts
`checkin_tracked`. Outcome events count only operations that carry this marker, so only
operations saved by a build that counts outcomes contribute to either side of the ratios.
The marker never reaches Flying Saucer: only the four named form fields are sent.

- **`checkin_delivered`** means accepted and cleared locally: `addToQueue.php` returned
  without a rejection and the operation's row was deleted. It doesn't prove the beer is on
  the member's queue. A recommendation with an empty body counts as delivered.
- **`checkin_attempt_failed`** counts each dispatch that was entered and failed, whether or
  not a request left the device. A local failure after the server accepted counts too, because
  the app then retries. A cancelled attempt doesn't count as failed, and an account change or a
  failure before dispatch (the status write or reload) counts nothing.
- **`checkin_needs_review`** counts each time the app wrote the operation as `failed` after
  an attempt, including a cancelled attempt on a recommendation or on an exhausted check-in.
  A status write that fails counts no review. It can repeat: every failed recommendation ends in review, and a manual retry of
  an exhausted check-in can end in review again. So `checkin_delivered + checkin_needs_review`
  can exceed `checkin_tracked`.
- The usage write is separate from the queue write. A crash between them loses one count.

## How it works

| Piece | File | Role |
|---|---|---|
| `UsageRecorder` | `Core/UsageRecorder.swift` | Live counters per dimension tuple, one pending batch, the session rule. Every change is one atomic write to `Application Support/Usage/state.json`. Freezing and acknowledging a batch apply only after they reach disk, so an unsaved batch is never sent. A count or session change whose write fails stays in memory and is saved by the next write. |
| `UsageHTTPTransport` | `Core/UsageTransport.swift` | POSTs to `{EnrichmentURL}/usage` with `X-API-Key`. Only a 204 deletes the batch. Nothing is retried immediately. |
| `UsageTelemetry` | `Core/UsageTelemetry.swift` | Keeps recorder calls in order, tracks whether the app is active, refreshes `lastActiveAt` once a minute, and flushes inside a background task on `.background` and when a session starts. |

A session starts on the first `.active` after launch or after a background when the
app was last in the foreground 3 or more hours ago. A flush sends up to 5 batches,
continuing only after each 204. A pending batch is dropped 7 days after it was frozen.

## Request contract

`Tests/Fixtures/usage-report.request.json` is the production encoder's output for a
canonical batch with every event; `usage-report.expected.json` is the hand-written
oracle. ufobeer's `contract-test/usageReport.contract.test.ts` runs the request
through the worker's real parser against this repository's `main`.

**Adding an event:** add it to the worker's `USAGE_EVENTS` and deploy first. Then add
the `UsageEvent` case, a count in `UsageContractTests.shuffledCounts`, the item in
`usage-report.expected.json`, and paste the new encoder output (printed by the failing
test) into `usage-report.request.json`. **Removing an event** goes the other way: the
app stops sending it first.

## Switching it on

Do not release a sending build unless ufobeer's usage contract passes against this
repository's `main`. A 204 makes the app delete its batch, so an encoder mismatch would
lose data silently.

1. In App Store Connect, update the app's privacy details (below).
2. Add `UsageTelemetryEnabled` with the **string** value `true` to the plist inside
   the Xcode Cloud secret `BEERSELECTOR_SERVICE_CONFIGURATION_BASE64`. The app reads
   that plist as `[String: String]`, so `ci_scripts/write-distribution-config.py`
   rejects any non-string value; a Boolean would otherwise drop every setting.
3. Mention the change in `TestFlight/WhatToTest.en-US.txt` for that build.

To switch it off, remove the key or set it to `false`. Counts keep accumulating
locally and are sent once it is on again, unless the pending batch is over 7 days old.

## Privacy details

From the worker plan. Purposes: **Analytics** and **App Functionality**. Linked to the
user through the install ID. **Not used for tracking**: never shared with third parties
or combined with other companies' data.

| Data | Apple category |
|---|---|
| Install ID | Identifiers → Device ID |
| Feature counts | Usage Data → Product Interaction |
| App version, `ai_status`, OS major | Diagnostics → Other Diagnostic Data |
| Client IP (worker request logs, 30 days; abuse prevention and debugging, never turned into a location) | Diagnostics → Other Diagnostic Data |
