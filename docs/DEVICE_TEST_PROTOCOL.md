# Physical iPhone test protocol

**Status: not yet performed.** Nothing below has been run on a device. CI covers
the algorithms, offline-rendered audio and the app loop with a simulated runner.
It cannot cover real pedometer timing, Bluetooth, a locked screen, battery or
Apple Music playback.

## Install

1. On a Mac with Xcode 16+: `brew install xcodegen`, then
   `cd ios && xcodegen generate && open Pacer.xcodeproj`.
2. Target **Pacer → Signing & Capabilities**: choose your team. A free Apple ID
   works for everything except Apple Music; that install expires after 7 days.
3. Connect the iPhone, enable Developer Mode if asked, press Run.
4. In Pacer: Settings → turn on **Diagnostics panel**. Check that the Run screen
   does *not* say "SIMULATED CADENCE".

After every test, open the run summary → **share icon** → save the CSV. It records
each cadence reading, the target, the audible tempo and every event with a time in
seconds, so results come from the file, not from memory.

## A. First 15 minutes (do these first)

| # | Do | Pass |
| --- | --- | --- |
| A1 | Start in Follow Me with Pacer Beats; allow Motion access | Music within 2 s of Start |
| A2 | Walk normally for 1 min | `initial_lock` ≤ 15 s after first steps; SPM within ±4 of a 30 s hand count ×2 |
| A3 | Jog 2 min at an even pace | At most 1 tempo change after settling; feet and beat agree |
| A4 | Lock the phone, pocket it, jog 3 min | Music continues; CSV rows continue without gaps over 10 s |
| A5 | Speed up clearly, hold 1 min | Audible tempo reaches new cadence ≤ 15 s; sounds like the song accelerating |
| A6 | Stop for 60 s, phone still locked | Music gets quieter ≤ 10 s, does not stop |
| A7 | Start again without touching the phone | Full volume ≤ 5 s, re-locks ≤ 15 s |

**A4 and A7 decide the most.** If rows stop while locked, iOS is suspending the app
and the fix is an `HKWorkoutSession` (see PRODUCT_STATUS, next stage).

Read these from the CSV of A2–A7:
- time between rows (expected 2–3 s; the engine is tested from 0.6 to 3 s);
- whether a stop produces a 0 reading or silence;
- pedometer lag: seconds from your actual change of pace to the first changed `raw_spm`.
  If that alone exceeds ~6 s, 10–15 s total is not reachable with CMPedometer and a
  raw-accelerometer estimator is the next step.

## B. Cadence matrix

3 minutes each, hand-count 30 s in the middle: walk (~110), easy (~155), steady (~165),
fast (~180), 6 × 30 s fast / 30 s easy, uphill then downhill. Repeat "steady" with
the phone in shorts pocket, armband, belt and hand.
Pass: ±4 SPM, no false stop, no reading at half or double the real cadence.

## C. Music

| # | Do | Pass |
| --- | --- | --- |
| C1 | My Music: add 10 songs you know, compare BPM with a tap count | ≥ 8 right (half/double counts as right) |
| C2 | Listen to one vocal song at cadence −10%, 0, +10% | Voices natural; note where it stops sounding good |
| C3 | Let a song end during a run | Next one fades in, no silence |
| C4 | Pace Me at your cadence +5 for 5 min | Steady tempo; gap text is right |
| C5 | Apple Music playlist, 5+ songs with BPM set | Plays; note whether speed really changes and whether pitch stays |
| C6 | C5 with the phone locked, 10 min | Songs advance; note whether tempo still adapts while locked |

C5 and C6 settle the two open Apple Music questions. If Apple ignores the speed
change, Pacer shows a notice after a few seconds; record the iOS version.

## D. Interruptions and audio devices

Call (declined and answered), Siri, a timer, navigation voice, AirPods removed from
ears, AirPods switched off mid-run, AirPods connected mid-run, wired → Bluetooth.
Pass: music resumes by itself after a call or Siri; headphone loss pauses and never
plays through the speaker for more than an instant; a new device takes over within 2 s;
play/pause/next work from the headphones and lock screen. Also judge Bluetooth delay:
does the beat still feel aligned?

## E. Battery

Full charge, screen locked, Bluetooth headphones, 45 min Follow Me. Note % before and
after, then repeat with the Music app alone on another day.
Pass: no more than ~3 percentage points worse than the Music app.

## Record

| Test | Date | iPhone / iOS | Headphones | Result | CSV file | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| | | | | | | |
