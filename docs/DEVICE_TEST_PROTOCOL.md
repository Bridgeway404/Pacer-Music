# The 20-minute run

**Status: not yet performed.** Install first: [INSTALL.md](INSTALL.md). Pacer records
everything itself (Settings → Record run diagnostics, on by default), so just run and
remember how it felt. Choose a flat, traffic-free loop and keep one ear on your surroundings.

## At home, the day before (10 minutes)

1. Open Pacer **from the Home Screen**, not from Xcode. Connect your headphones.
2. **Pacer Beats**, Follow Me, Start Run. Lock the phone, pocket it, walk around for one
   minute. Music plays, and the number is plausible when you look. End.
3. Optional but better than beats: add 5–10 of your own DRM-free songs under **My Music**.
4. **Apple Music** (skip if it reports an error; note the text):
   - Choose a playlist. Give at least 5 songs a BPM: tap a song → **Play song** → tap along → Save.
   - Run **Check tempo control** with the screen on. Run it again and lock the phone
     right after tapping. For both: what did it say, and did voices change height?
   - Start a run with Apple Music, lock, walk for two minutes, End. If the summary says
     **iOS put Pacer to sleep**, turn on Settings → **Locked-screen helper**.

## Part 1: Pacer Beats or My Music (13 minutes)

Phone locked in your pocket except where noted. Times are approximate.

| Minute | Do | Looking for |
| --- | --- | --- |
| 0–2 | **Follow Me**, Start Run, lock, walk | Music at once, settles on your steps |
| 2–5 | Easy jog, even | Beat fits your feet and stays calm |
| 5–6½ | Clearly faster | Song speeds up with you; count the seconds |
| 6½–8 | Back to easy | Slows down again |
| 8–9 | **Stand still** for a full minute | Music gets quieter, does not stop |
| 9–10 | Jog again, phone untouched | Full volume, finds you again |
| 10–12½ | Unlock, **Pace Me**, target 5 above your number, lock | Steady beat that pulls you along |
| 12½–13 | Pause and play with the headphones, then **End** | Buttons work |

## Part 2: Apple Music (7 minutes)

| Minute | Do | Looking for |
| --- | --- | --- |
| 13–14 | Music → Apple Music, **Follow Me**, Start, lock | Starts by itself |
| 14–16 | Easy jog | Song near your cadence |
| 16–18 | Clearly faster | *Tempo check passed:* song speeds up. *Otherwise:* normal speed, and the next song fits better |
| 18–19 | Skip once with the headphones | Next song suits your current pace |
| 19–20 | Switch the headphones off and on, press play, **End** | Pauses, then continues |

## Afterwards

Settings → **Saved logs** → **Share all** (AirDrop, Mail or Files; also in the Files app
under Pacer). Send them back with one line each:

1. Did it feel like the music was following **you**? (1–10)
2. Did faster or slower music sound natural?
3. Anything wrong, and roughly at which minute?

## Reading the log

| Question | Where | Good |
| --- | --- | --- |
| How fast does it adapt? | `adapt_latency_s` on "adapted to…" rows | ≤ 15 s |
| Is the sensor quick enough? | Time between `reading` rows | ≤ 3 s |
| Does it survive the lock? | "iOS suspended Pacer" events; `app_state` | None |
| Does the song really change speed? | `requested_rate` against `measured_rate` | Within 0.03 |
| Does the player tell the truth? | `reported_rate` against `measured_rate` | Equal |
| Calm at an even pace? | `target_spm`, minutes 3–5 | At most 1 change |
| False stops? | `cadence_state` = stopped | Only minutes 8–9 |
| Errors | `event` starting "error:" | None |

The delay counts from the first changed sensor reading. How long the iPhone itself needs
to notice your change is not included; compare with the seconds you counted.

## Decision

- **Part 1 passes and feels ≥ 7:** the idea works. Tune, then invite a few testers.
- **Adaptation over 15 s and readings over 3 s apart:** replace the pedometer with our own
  step detection from the raw motion sensor.
- **Apple Music rate not obeyed, or Pacer suspended even with the helper:** keep Apple
  Music as song selection and make My Music the main path.

## Later, not in this run

Cadence against a hand count (walk, easy, fast; pocket, armband, hand) ±4; phone call and
Siri; AirPods connected mid-run; battery over 45 minutes, no more than about 3 points
worse than the Music app.
