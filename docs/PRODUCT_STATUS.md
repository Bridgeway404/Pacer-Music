# Pacer product status

_Source of truth. Last updated 2026-12-24. Update it whenever a claim below changes,
and move a row to "verified" only with evidence someone else can open._

## Stage: 3 of 7, Functional MVP (Simulator only)

| Stage | Reached? |
| --- | --- |
| 1 Concept | Yes |
| 2 Technical prototype | Yes; where the project really stood before December 2026 |
| **3 Functional MVP** | **Yes, in the iOS Simulator with a simulated runner** |
| 4 Integrated MVP | No. Needs protocol sections A–C passed on an iPhone |
| 5 Private beta ready | No. Needs section D–E, plus signing and TestFlight |
| 6 Public beta ready | No |
| 7 Production | No |

**No part of Pacer has been run on a physical iPhone.** Everything below marked
"verified" was verified by automated tests.

## What was wrong before (commit `c35a4f8`)

| Finding | Evidence |
| --- | --- |
| Follow Me could not lock on when readings came more than 2.5 s apart, which is typical of the iPhone pedometer. CI missed it because the simulated runner reports every 0.6 s | Measured: never locked at 2.56, 3.0 or 4.2 s |
| The simulated runner was the default cadence source, even on an iPhone | Code |
| Music did not start by itself in Follow Me; Apple Music queued one song and stopped | Code |
| After a stop, the fallback reported the whole-run average as current cadence | Code |
| Pausing music on a stop would let iOS suspend the app behind a locked screen | Code and Apple's documentation |
| No recovery from calls, Siri or headphone changes | Code |
| Built-in beats were connected with a mismatched audio format, a **suspected** crash | Code only; the CI job meant to confirm it was cancelled before running |
| The status document said features worked on a device | No such test existed |

## Status by area

V = verified by automated tests · U = implemented, unverified on a device · P = partial ·
S = simulated · M = missing · B = blocked

| Area | Before | Now | Evidence and limits |
| --- | --- | --- | --- |
| Cadence engine | P | V | 95 PacerKit tests at reading intervals from 0.6 to 4.2 s: smoothing, spikes, stop/resume, half/double time |
| iPhone pedometer | P | U | Real sensor is the default. Actual delay and accuracy unknown |
| Follow Me | P | V in Simulator, U on device | 154→170 SPM followed in 12.1 s end to end. At a 3 s reading interval the engine alone takes 12 s, so 10–15 s is likely but tight |
| Pace Me | P | V in Simulator, U on device | Target steers music at once; shows the gap; works without a sensor |
| Tempo, pitch preserved | P | V | Rendered audio within 1% of requested tempo; a 440 Hz tone stays 440 Hz from 0.8× to 1.25×. Sound quality with real songs not judged |
| Transitions, ducking | M | V | 3 s crossfade, lower volume on stop |
| Interruptions, headphones | M | V with simulated events, U on device | Call, unplugging, new output |
| My Music (own files) | M | V | Import, on-device BPM, playback. BPM accuracy measured on synthetic audio only |
| Apple Music | P | U | Playlist, queue, BPM, Apple's playback-rate control with a check that it obeys. Cannot run in the Simulator |
| Spotify | M | B | Its policy rules out mixing and altering. See [INTEGRATIONS](INTEGRATIONS.md) |
| Run screens | P | V | Automated journey: onboarding → run → adapt → end → summary → history. Look and feel not yet judged by a person |
| Lock screen controls | M | U | Pacer Beats and My Music; Apple Music supplies its own |
| Saving runs | P | V locally, U in cloud | Copy every 30 s; older saved runs still load. Cloud tables have never held a row |
| Background running | P | U | Background audio was already declared, but stops paused it. Now relies on continuous audio. Protocol A4 and C6 |
| App Store readiness | M | P | Privacy manifest and purpose texts done. Missing: account deletion in the app, required since accounts can be created (guideline 5.1.1(v)); privacy policy; store listing |

## Deliberate behaviour changes

- One zero reading no longer counts as a stop; two seconds of them do.
- Silence from the sensor counts as a stop after 6–12 s, scaled to its reading interval.
- When the runner stops, music gets quieter and pauses only after 3 minutes.
- Peak cadence is taken from the smoothed value, so glitches no longer inflate it.
- The music source cannot be changed during a run.

## How to verify

- Engine: `swift test --package-path ios/PacerKit`
- App: the "iOS Simulator tests" CI job. Lines starting `PROBE` are measurements. The
  `ios-test-results` artifact holds screenshots of each screen.
- Device: [DEVICE_TEST_PROTOCOL.md](DEVICE_TEST_PROTOCOL.md). **Not performed.**

## Next, in order

1. **Run protocol section A on an iPhone** (15 minutes). It decides what comes next.
2. If the phone suspends Pacer while locked: add `HKWorkoutSession` (iOS 26 on iPhone).
   If the pedometer is too slow: estimate cadence from the raw accelerometer.
3. Protocol C5–C6: does Apple Music obey tempo changes, and does it adapt while locked?
4. Tune thresholds against the recorded CSV files.
5. For TestFlight: signing, account deletion or removal of accounts, privacy policy.

## Open decisions for the owner

- **Accounts:** they are optional, unused so far, and bring the account-deletion duty and
  the cost of a hosted database. Removing them from the first beta would be simpler.
- **Repository visibility:** it is public; an earlier status note said private was wanted.
- **Pricing:** Apple's terms forbid charging for access to Apple Music, so a paid tier
  must not be what unlocks it.
