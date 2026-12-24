# Install Pacer on your iPhone

_Free, about 30 minutes the first time, mostly Xcode downloading. Nothing is published._

## Which way

| | Cost | Effort | Lasts | Apple Music |
| --- | --- | --- | --- | --- |
| **Xcode + free Apple ID (start here)** | 0 | Cable, once a week | [7 days, then press Run again](https://developer.apple.com/support/compare-memberships/) | Probably not: [a developer with a free account got a token error and was told MusicKit needs paid membership](https://developer.apple.com/forums/thread/706861). (seen as a search excerpt). Trying costs nothing |
| Xcode + paid membership | [99 USD a year](https://developer.apple.com/programs/whats-included/) | Cable | About a year | Yes, once switched on (below) |
| TestFlight | Same membership | Upload, app record; then installs without a cable | 90 days per build | Yes |

Pacer Beats and My Music, which carry the full Follow Me and Pace Me experience, need
only the free route. Reinstalling over the old copy keeps your runs and songs.
Do not buy a membership before a run has convinced you.

## You need

- A Mac with **Xcode 16 or later** (free, Mac App Store). If your iPhone runs a very new
  iOS, use the newest Xcode; an old one refuses the phone.
- An iPhone with iOS 17 or later, and its cable.

## Steps

1. **Open Xcode once** and let it install what it asks for, including iOS support.
2. **Get the code.** Open Terminal and paste:
   ```bash
   cd ~ && git clone -b claude/pacer-music-audit-sprint-qb91rw https://github.com/Bridgeway404/Pacer-Music.git
   ./Pacer-Music/ios/setup.sh
   ```
   Xcode opens with the project. (If macOS offers "command line developer tools", accept
   and repeat.) Wait until package loading at the top has finished.
3. **Add your Apple ID:** Xcode → Settings → Accounts → **+** → Apple ID.
4. **Sign:** click the blue **Pacer** icon at the top left → target **Pacer** →
   **Signing & Capabilities** → tick **Automatically manage signing** → **Team**: your
   name (Personal Team). If the bundle identifier is reported as taken, change it to
   something of your own, such as `com.yourname.pacer`.
5. **Connect the iPhone**, unlock it, tap **Trust**. Choose it in the device menu at the
   top of Xcode.
6. **Developer Mode**, if Xcode asks: iPhone Settings → Privacy & Security →
   Developer Mode → on → restart.
7. **Press ▶ (Cmd-R).** The first build takes some minutes. If the iPhone says
   "Untrusted Developer": Settings → General → VPN & Device Management → your Apple ID →
   **Trust**, then press ▶ again.
8. **Press ■ in Xcode, unplug, and open Pacer from the Home Screen.** This matters: an
   app started by Xcode is not put to sleep like a normal one, so locked-screen results
   would be false.
9. In Pacer choose your music, press **Start Run**, allow **Motion & Fitness**. The
   screen must *not* say "SIMULATED CADENCE".

**Update or renew after 7 days:** `cd ~/Pacer-Music && git pull && ./ios/setup.sh`, then
steps 5, 7 and 8. The script remembers your team.

## Apple Music with a paid membership

At developer.apple.com → Certificates, Identifiers & Profiles → Identifiers → your bundle
identifier → **App Services** → tick
[**MusicKit**](https://developer.apple.com/help/account/services/musickit) → Save. Then
press ▶ again. There is no MusicKit capability to add in Xcode;
[that is normal](https://developer.apple.com/forums/thread/784114).

## If something fails

| Message | Do |
| --- | --- |
| "Xcode is missing or not set up" | Run the command the script prints |
| "Failed to register bundle identifier" | Step 4: use your own identifier |
| "Unable to install… maximum number of apps" | A free account allows 3 such apps per phone; delete one |
| Device greyed out, "not supported by this version" | Update Xcode |
| Pacer no longer opens after a week | Expired; press ▶ again |
