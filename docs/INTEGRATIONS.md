# Music and data integrations

_Researched 2026-12-24 against official documentation where reachable. Items marked
† come from search excerpts of the official page, because this environment could not
open the page itself; re-read them before relying on exact wording._

## Two experiences, kept distinct

- **Adaptive tempo** — the song itself speeds up and slows down with the runner,
  pitch preserved. Pacer renders the audio. Needs audio Pacer may process:
  **Pacer Beats** and **My Music** (DRM-free files).
- **Streaming** — the provider renders the audio. Pacer picks songs near the
  runner's cadence and, on Apple Music only, asks Apple's player to change speed
  slightly.

| | Pacer Beats | My Music | Apple Music | Spotify |
| --- | --- | --- | --- | --- |
| Sign-in | none | none | Yes, MusicKit | Yes, OAuth (≤5 users in development mode†) |
| Playlists/library | bundled | files; DRM-free iTunes songs | Yes | Yes |
| BPM | exact | measured on-device, correctable | Not in catalog; library "BPM" field, or tap once | No: Audio Features closed to new apps since 2024-11-27† |
| Playback control | full | full | queue, play/pause/skip | Premium required† |
| Change tempo | ✅ 0.80–1.25× | ✅ 0.80–1.25× | ⚠️ official API, 0.88–1.14× here, unverified on device | ❌ |
| Pitch preserved | ✅ measured in CI | ✅ same engine | not documented; test C5 | n/a |
| Raw audio processing | ✅ ours | ✅ user's own files | ❌ | ❌ |
| Crossfade / ducking | ✅ | ✅ | ❌ | ❌ prohibited |
| State in Pacer | working in CI | working in CI | implemented, unverified | not built, by decision |

## Apple Music

**Correction to earlier versions of this document.** They said MusicKit offers no tempo
control and no BPM is reachable. Both were wrong:

- [`MusicPlayer.State.playbackRate`](https://developer.apple.com/documentation/musickit/musicplayer/state-swift.class/playbackrate)
  is `{ get set }`: "Setting the value of this property changes the playback rate accordingly."
  Apple disabled it for subscription content in iOS 15.4 and
  [restored it in 15.5](https://9to5mac.com/2022/05/06/ios-15-5-re-enables-api-to-let-apple-music-third-party-clients-change-playback-speed/).
  An Apple engineer notes [`play()` resets it to 1.0](https://developer.apple.com/forums/thread/687931),
  and a developer reported it
  [ignored on iOS 16.4.1](https://gist.github.com/Czajnikowski/5eed414975baec3dbb0b59f3316eecfa).
  We found nothing about iOS 17 or later. Pacer therefore sets it on both sides of
  `play()`, reads it back every second, and after repeated misses tells the runner and
  switches to song selection.
- [`MPMediaItem.beatsPerMinute`](https://developer.apple.com/documentation/mediaplayer/mpmediaitem/beatsperminute)
  exposes the "BPM" field of library songs. It is usually empty unless the user or a
  tagging tool filled it. The MusicKit `Song` type has no tempo property.

**Limits we respect** (Apple Developer Program License Agreement 3.3.6(D)): play
MusicKit content "only as rendered by the MusicKit APIs"; no downloading, uploading or
modifying it; users start playback themselves and keep standard controls; no charging
for or monetizing access to Apple Music. The last point matters for pricing: a paid
tier must not be what unlocks Apple Music. App Review 4.5.2 repeats this. We found no
clause about playback rate in the sections read (3.3.8 onward was not read).
Pacer does not analyze Apple's preview clips to get BPM, because that would mean
downloading MusicKit content.

**Setup:** paid developer account, MusicKit app service enabled for
`com.bridgeway404.pacer`, a device with an active subscription. No playback in the
Simulator.

**Open:** does iOS keep Pacer running (and measuring) behind a locked screen when
Apple's player, not Pacer, produces the audio? If not, the queued songs still play but
stop adapting. Test C6 answers it.

## My Music (DRM-free files)

The practical route to the full product with real songs, today, at no cost. Files
through the system file picker, or purchased/ripped songs through the system song
picker (`hasProtectedAsset == false` with an `assetURL`). Tempo estimation runs on the
phone (`BpmEstimator`); half/double errors do not matter to a runner. Accuracy is
measured on synthetic material only; test C1 covers real songs.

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
