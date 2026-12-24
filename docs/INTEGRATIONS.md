# Music and data integrations

_Researched 2026-12-24 against official documentation where reachable. Items marked
† come from search excerpts of the official page, because this environment could not
open the page itself; re-read them before relying on exact wording._

## Capability matrix

**V** verified by automated tests · **D** works by design or documentation, but needs the
device run · **?** contradictory evidence, only a test on your iPhone can tell · **✗** not
available or not permitted. Nothing has been verified on a physical iPhone.

| | Pacer Beats | My Music (DRM-free files) | Apple Music subscription | Spotify |
| --- | --- | --- | --- | --- |
| **Real playback-rate change** | **V** 0.80–1.25× | **V** 0.80–1.25× | **?** official control, reported broken on iOS 17 (background) and 26.0 | ✗ prohibited† |
| **Pitch preserved** | **V** 440 Hz stays 440 Hz | **V** same engine; sound of real songs: D | **?** not documented; one user says kept | ✗ |
| **BPM available** | **V** exact | **V** measured on the phone; real songs: D | ✗ from Apple. The library "BPM" field, or tapped in once: D | ✗ closed to new apps† |
| **Adaptive track selection** | **V** | **V** | **D** logic tested, Apple's queue not | Possible only with typed-in BPM; not built |
| Crossfade, quieter when you stop | **V** | **V** | ✗ | ✗ prohibited† |
| Keeps adapting while locked | **D** | **D** | **?** needs a test; optional helper | – |
| Headphone and lock-screen buttons | **D** | **D** | **D** Apple's own | – |
| Accounts and cost | none | none | subscription, and probably paid developer membership | Premium, max. 5 testers† |

## Can Apple Music deliver Follow Me and Pace Me?

**Not the experience as envisioned, and it must not be promised.** What it can deliver
dependably is good song choice: the next song suits your cadence, at its normal speed.
Songs that bend to your steps are certain only with Pacer Beats and My Music.

| Needed | Apple Music |
| --- | --- |
| Song speeds up and slows down with you | Allowed on paper. In March 2022 an Apple engineer wrote that rate changes were for owned songs only; two months later Apple [reversed this and re-enabled subscription songs](https://developer.apple.com/forums/thread/702397) in iOS 15.5. The control is [documented as settable](https://developer.apple.com/documentation/musickit/musicplayer/state-swift.class/playbackrate) |
| …dependably | No. It regressed in 15.4 and in the 16.1 betas. On **iOS 17** a developer reports that changes made [in the background are ignored while the requested value is still reported](https://developer.apple.com/forums/thread/735875)‡. On **iOS 26.0** three developers report that the older form of Apple's app player [forces the rate to 0 or 1, with noise and dropouts; fine on iOS 18](https://developer.apple.com/forums/thread/801861). No reply from Apple there, and we found no confirmation of a fix |
| …with natural voices | Undocumented. One developer says [pitch is kept](https://developer.apple.com/forums/thread/702397); an app tested in a browser found [warbling and pitch changes](https://github.com/rudilopez/classtempo/pull/23) and gave up |
| Pacer knows each song's tempo | No. The runner taps it in once per song, or has tagged the library |
| Smooth transitions, quieter when you stop | No control over either |
| Pacer awake behind a locked screen | Apple promises that [the music continues](https://developer.apple.com/documentation/musickit/applicationmusicplayer), not that the app does. The pedometer [stops while an app is suspended](https://developer.apple.com/documentation/coremotion/cmpedometer/startupdates(from:withhandler:)) |

‡ Read as a search excerpt only; the page refused to load.

**What Pacer does about it.** Apple Music plays at normal speed by default. The in-app
**tempo check** plays a song at 100, 110 and 90% and compares the song position with the
clock, so a player that merely accepts the command is caught. Only a pass unlocks tempo
changes, and only for that iOS version. During a run the same measurement continues; ten
seconds of disobedience and Pacer returns to song choice. Pitch must be judged by ear.

Other running apps advertise similar features; we could not open their pages to check how.

## Apple Music, further rules

**Limits we respect** (Apple Developer Program License Agreement 3.3.6(D)): play
MusicKit content "only as rendered by the MusicKit APIs"; no downloading, uploading or
modifying it; users start playback themselves and keep standard controls; no charging
for or monetizing access to Apple Music. The last point matters for pricing: a paid
tier must not be what unlocks Apple Music. App Review 4.5.2 repeats this. We found no
clause about playback rate in the sections read (3.3.8 onward was not read).
Pacer does not analyze Apple's preview clips to get BPM, because that would mean
downloading MusicKit content.

**Setup:** see [INSTALL.md](INSTALL.md). No playback in the Simulator.

## My Music (DRM-free files)

The practical route to the full product with real songs, today, at no cost. Files
through the system file picker, or purchased/ripped songs through the system song
picker (`hasProtectedAsset == false` with an `assetURL`). Tempo estimation runs on the
phone (`BpmEstimator`); half/double errors do not matter to a runner. Accuracy is
measured on synthetic material only; the run covers real songs.

## Spotify — do not build now

1. **Mixing is prohibited**†: "Do not permit any device or system to segue, mix, re-mix,
   or overlap any Spotify Content with any other audio content"
   ([policy](https://developer.spotify.com/policy)). The
   [compliance tips](https://developer.spotify.com/compliance-tips) name DJ-style mixes
   as a disallowed use.
2. **Altering content is prohibited**†: the platform "can not be used to develop
   applications that alter Spotify Content"
   ([iOS SDK](https://developer.spotify.com/documentation/ios/reference)). No tempo change.
3. **No BPM**†: Audio Features and Audio Analysis are
   [closed to new apps](https://developer.spotify.com/blog/2024-11-27-changes-to-the-web-api),
   and analyzing Spotify content is itself prohibited.
4. **Access**†: development mode allows
   [five users, all Premium](https://developer.spotify.com/blog/2026-02-06-update-on-developer-access-and-platform-security).
   As of [December 2026](https://developer.spotify.com/blog/2026-12-08-updates-to-spotify-for-developers)
   any registered business may apply for the Business Tier; the 250,000-user threshold is
   gone. New terms bind existing developers from **2027-01-07** and should be read first.

What would remain is choosing the next song by BPMs the user typed in, with a hard gap
between songs. Whether even that is allowed for a commercial running app is a question
for Spotify. The schema and URL parser stay in place in case the answer is yes.

## Nike Run Club

Not feasible live, and not needed. We found no official public API; the ones described
online are reverse-engineered. NRC can [write to Apple Health](https://www.nike.com/help/a/connect-nrc-health-app)
after a run, which is useful for history but not for adapting music. Pacer and NRC can
run side by side, since the pedometer is shared by the system.

## Cadence sources

| Source | State |
| --- | --- |
| Core Motion (`CMPedometer`) | Default on iPhone. Implemented, unverified on a device. Low battery use, any orientation. Apple documents that updates stop while an app is suspended, so audio must keep playing. |
| Simulated runner, tapping | Working; labelled on the Run screen so they cannot pass for a measurement |
| `HKWorkoutSession` on iPhone | Candidate for reliable background running. WWDC25 brought live workouts to iPhone with iOS 26. Not built. |

## Backend (Supabase)

Optional account; runs sync to `run_sessions`, `cadence_samples`, `playback_decisions`
under row-level security. Checked 2026-12-24: project healthy, one informational
advisor (the token vault has no policies, by design), and **zero rows in every table**,
so cloud sync has never been used for real. No schema change in this sprint.
