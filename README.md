# JellyJelly

A native Jellyfin client for the Mac, iPhone, iPad, Apple TV, and Apple Watch, modeled on [JellyGoose](https://jellygoose.app) and built around a YouTube library stored as series (one series per channel).

## Features

- **Subscription feed on Home**: new and unwatched videos from all channels, newest upload first (Jellyfin `PremiereDate`, falling back to the date added), with a channel strip to filter, favorite channels first, and unwatched counts.
- **Continue on Home**: the first row on Home holds everything you started and didn't finish, the one played last first: movies, episodes, and videos from your channels, audiobooks, and albums and playlists. Clicking one continues where you left off; an album or playlist continues with the song you were at. Jellyfin doesn't keep track of albums and playlists, so JellyJelly remembers them on each device until they're played to the end. Right-click one to remove it.
- **Stays up to date**: pages reload from the server every hour, and when you come back to JellyJelly after at least 5 minutes, so new videos and progress from other devices show up on their own. Long lists keep their length and scroll position. Refresh (⌘R) reloads right away.
- **Direct Play first**: the player requests the original file (`/Videos/{id}/stream?static=true`), so the server doesn't transcode. Stats show the server's reported play method, so transcoding would be visible immediately.
- **Optional server transcoding**: for files neither engine can decode, like MKV or VP9 without mpv installed, turn on Settings → Playback → Allow server transcoding. The server then streams the file as HLS for AVPlayer, copying the video and audio streams AVPlayer can decode and converting the rest to H.264 and AAC. Downloads always play the original file. Your Jellyfin user needs the permission to play media that requires transcoding.
- **Two engines**, picked per file:
  - AVPlayer for MP4/MOV with H.264/HEVC and native audio
  - libmpv for everything else (MKV, WebM, VP9, AV1, Opus, PGS, …)
- **Buffering**: configurable read-ahead (default 3 minutes), an in-memory cache, pre-buffering before start, automatic HTTP reconnects, and an adaptive refill target that grows after stalls. AVPlayer streams through a temporary disk cache filled by a single sequential download, so data AVPlayer drops from its own buffer comes back from disk instead of the server.
- **Resume**: progress is reported every 10 seconds, on pause and seek, on close, and when the app quits. You choose whether to always resume or to be asked.
- **Picture in picture** (press `P`, or ⌥⌘P from anywhere in the app): the video moves into a small floating window that stays on top, across Spaces and next to full-screen apps, so you can keep browsing the library or use other apps. Drag it and it snaps into the nearest screen corner (hold ⌘ to place it anywhere), resize it from its corners and edges, and hover over it for play/pause, skipping, and the progress bar. Double-click or press Esc to return to the full player. It works with both engines, and app-rendered subtitles and the segment skip button carry over. By default, a playing video also moves into picture in picture when you switch to another app and returns to the full player when you come back (Settings → Playback). On the iPhone and iPad, swipe the video down or tap the picture in picture button to shrink it into a mini player in the lower corner, so you can keep browsing: tap it or swipe it up to return to the full player, swipe it to the right to close it. Switching to another app hands the video to the system's picture in picture, and returning from it opens the full player.
- **Stats overlay** (press `I`): play method, file, codecs, decoder (hardware or software), dropped frames, buffer level and graph, download rate, and stalls.
- **Playback logs**: every video gets a log of what happened while it played, for tracking down problems like audio that drops out or a video that stops loading: the file and its streams, the engine and its settings, waiting for data, network errors and retries, changes to audio and video tracks and to the audio output, and what you did. Every 10 seconds it notes the position and buffer, and every minute and whenever something goes wrong, everything the stats show. Opening the stats marks the moment. The last 30 logs are kept in `~/Library/Logs/JellyJelly/Playback` on the Mac and in the app's caches elsewhere; Settings → Troubleshooting opens or shares them, or sends one to the Jellyfin server, whose dashboard lists it under Logs. Access tokens are left out.
- **Downloads for offline viewing and listening**: right-click any movie, episode, video, song, or audiobook, or use the download button on its page. Series, seasons, channels, albums, playlists, and audiobooks made of several files download in one go, right away, and downloading again fetches only what's missing; right-click a series, season, or channel to download only its unwatched videos. Once everything is downloaded, the download button on its page says so and removes the downloads; while they download, it cancels them. The original file is stored together with subtitles, chapters, media segments, and artwork in `~/Library/Application Support/JellyJelly/Downloads`. Downloaded items always play from disk, songs included, so they also play while the server can't be reached. Progress made offline is synced to the server once it can be reached again. Downloading requires the "Allow media downloading" permission on your Jellyfin user.
- **Offline mode**: when the server can't be reached, JellyJelly opens right away instead of waiting for it. Pages you opened before show what they showed then, limited to what you downloaded, so series, channels, albums, and playlists play their downloaded items in the same views; pages you never opened are put together from the downloads where possible. Videos and songs that aren't downloaded are skipped in queues. The sidebar shows "Offline" (on the iPhone, a badge at the top of the page); JellyJelly checks for the server in the background, and as soon as it's back, pages reload, progress made offline is synced, and interrupted downloads continue. The saved pages take up to 200 MB in `~/Library/Caches/JellyJelly/Responses`.
- **Music**: libraries of the type "Music" get their own sidebar section with Listen Now (recently played and added, your playlists with favorites first, most played, favorite songs, albums to discover), albums, artists, songs, and playlists, each with sorting, a favorites filter, and an A–Z index. Album pages group songs by disc; artist pages show top songs, albums, and the albums an artist appears on. Music also shows up in Search and Favorites.
- **Now Playing**: a player bar at the bottom of the window, and a full view with the artwork, the queue, and lyrics (press ⌘P). The queue shows the history and what's up next. Drag songs to reorder them, click one to jump to it, and use shuffle and repeat (all or one). Right-click any song, album, artist, or playlist to play it next, add it to the queue, or start a Jellyfin Instant Mix. The next song is loaded ahead of time so it follows without a pause, and the queue is restored at the next launch. Timed lyrics follow the song; click a line to jump there. Music plays the original file when the Mac can decode it and is otherwise streamed as AAC; Settings → Music → Streaming quality caps the bitrate. Media keys, Now Playing in Control Center, and the Dock menu control music too.
- **Audiobooks**: libraries of the type "Books" show their audiobooks in the sidebar, with Continue Listening, sorting by title, author, date added, or date played, a filter, and an A–Z index. A book is a single file, usually an M4B with chapters, or a folder of files that share an album tag, which play one after another as one book; without chapters in the files, every file is a chapter. A book's page shows its progress and chapters, and clicking a chapter plays it. While a book plays, the player bar and Now Playing show the chapter with its own progress bar, skip back and forward (15 and 30 seconds by default, Settings → Audiobooks), move between chapters (⌘← and ⌘→, skipping with ⇧⌘← and ⇧⌘→), and set the speed from 0.75× to 3×. The sleep timer pauses after a number of minutes, fading out, or exactly at the end of the chapter (for music, the end of the song). Listening continues where it was left, also across files and on other Jellyfin apps; downloaded books keep their position offline and sync it once the server can be reached again.
- **Playlists**: create, rename, and delete playlists, add songs, albums, or artists to them, remove songs, and drag songs into a new order. Changes are saved on the server, so other Jellyfin apps see them.
- **Settings sync through iCloud**: the color scheme, the YouTube settings, and on the Mac the language and updates stay the same on all your devices signed in to iCloud, as far as each device offers them. Settings for playback, like speed, subtitles, buffering, and streaming quality, stay separate on each device, as do the volumes. Each device can turn syncing off in Settings → Sync; turning it on again takes the settings from iCloud.
- **Filter any page**: every page that lists things has a filter field that narrows it down as you type: libraries, Subscriptions, Favorites, Downloads, channels, a series' episodes, albums, artists, playlists, and an audiobook's chapters. On the iPhone and iPad, a filter button among the page's buttons or beside its title opens it at the bottom of the screen, above the keyboard; closing it clears the filter. Libraries, channels, and Subscriptions load in pages, so the server searches them, from two characters on. Everywhere else, each word you type has to appear in the title, series, album, or artist, ignoring case and accents. Songs and episodes you find this way play with the rest of their album, playlist, or season, as without a filter. Playlists can't be reordered while filtered.
- Chapters, trickplay scrub previews, skipping intros, credits, and sponsors via Jellyfin media segments, Up Next with autoplay, subtitles, audio tracks, playback speed, Now Playing and media keys.
- Six color schemes (Violet Signal, Ember, Evergreen, Blue Hour, Rose Noir, True Black), channel pages, library browsing with sort, filter, and A–Z index, search, favorites, and Quick Connect.

## Requirements

- macOS 15 or later, Xcode 26+, [XcodeGen](https://github.com/yonaskolb/XcodeGen)
- For the Apple TV app, tvOS 26.2 or later
- For the Apple Watch app, watchOS 26.2 or later
- Jellyfin 10.10 or later (tested against the 12.2 API)
- mpv, for anything AVPlayer can't open:

  ```sh
  brew install mpv
  ```

  libmpv is loaded at runtime from `JellyJelly.app/Contents/Frameworks`, `/opt/homebrew/lib`, or `/usr/local/lib`. Without it, the app still runs and plays MP4/MOV files with AVPlayer, and everything else if you allow server transcoding.

## Build

```sh
xcodegen generate
xcodebuild -project JellyJelly.xcodeproj -scheme JellyJelly -configuration Release -derivedDataPath build/DerivedData -allowProvisioningUpdates build
open build/DerivedData/Build/Products/Release/JellyJelly.app
```

Or open `JellyJelly.xcodeproj` in Xcode after running `xcodegen generate`. Signing needs a development provisioning profile because of the iCloud entitlement for syncing the settings. `-allowProvisioningUpdates` lets Xcode create it, like Xcode itself does with automatic signing, which needs your Apple account in Xcode → Settings → Accounts.

## Installing and updating

Download `JellyJelly-x.y.z.dmg` from the [latest release](https://github.com/MatzeKitt/jellyjelly-app/releases/latest), open it and drag `JellyJelly.app` to Applications. Releases are signed with Developer ID and notarized, so the app opens without a Gatekeeper warning. Releases before Developer ID signing were ad-hoc signed. For those, macOS blocks the first launch: open it once, then go to System Settings → Privacy & Security and click "Open Anyway".

After that, JellyJelly updates itself with [Sparkle](https://sparkle-project.org). It checks for updates once a day, or whenever you choose JellyJelly → Check for Updates…. You can turn on automatic installation in Settings → Updates.

## Crash reports

When JellyJelly crashes, it sends a report to the developer the next time it starts, so the crash can be fixed. To turn that off, turn off Settings → Troubleshooting → Send crash reports, on each device.

The reports go to `rustrak.kittmedia.com`, the developer's own server. It runs [Rustrak](https://rustrak.dev), an open source error tracker, so no third party receives them. The app creates them with the [Sentry SDK](https://github.com/getsentry/sentry-cocoa).

A report contains:

- where in the code the app crashed, and what its other threads were doing at that moment
- the error message, and the file paths of the app and the system libraries it uses (on a Mac, these contain your user name if the app is in your home folder)
- the version of the app and when it was started
- the device model, the system version, the region setting and the memory

It contains no account and no ID of you or your device. As with every connection, the server sees the IP address the report comes from. Nothing is sent unless the app crashes: no usage statistics, no network requests and no screenshots. The Apple Watch app sends no reports at all.

For development: [`CrashReporter.swift`](JellyJelly/App/CrashReporter.swift) is the same in all of the developer's apps, and [`CrashReporterDSN.swift`](JellyJelly/App/CrashReporterDSN.swift) names the Rustrak project the reports go to, one per app and platform. Debug builds report nothing, unless they get a DSN in the environment variable `CRASH_REPORTER_DSN`. Then `kill -SEGV <pid>` makes a report to try it with. Crashes aren't reported while a debugger is attached.

## Releasing

Pushing a version tag builds, signs, and publishes a release:

```sh
git tag -a v1.2.3 -m "Release notes in Markdown"
git push origin v1.2.3
```

The [release workflow](.github/workflows/release.yml) uses the tag as the app version (`MARKETING_VERSION` and `CURRENT_PROJECT_VERSION`), so tags must look like `v1.2.3`. The release notes come from the tag message. A lightweight tag gets a list of commits since the previous tag instead. The workflow publishes the app in a disk image together with `appcast.xml`, the Sparkle feed the app reads from the latest release.

The workflow signs the app with the Developer ID Application certificate and the hardened runtime. It exports the archive with [ExportOptions-DeveloperID.plist](Support/macOS/ExportOptions-DeveloperID.plist), which re-signs Sparkle's nested helpers, and then notarizes it and staples the ticket. The hardened runtime only loads libraries signed by the same team and doesn't allow code generated at runtime, so the app has two entitlements for libmpv: `com.apple.security.cs.disable-library-validation` to load it from Homebrew, and `com.apple.security.cs.allow-unsigned-executable-memory` for the LuaJIT that runs mpv's built-in scripts. Syncing the settings needs the iCloud entitlement, which macOS only accepts together with a provisioning profile: create a Developer ID profile for the App ID `com.kittmedia.JellyJelly` with iCloud enabled, in the developer portal under Certificates, Identifiers & Profiles → Profiles. The workflow installs it, signs the app with it, and checks that the exported app contains it. Signing needs these repository secrets:

| Secret | Content |
| --- | --- |
| `DEVELOPER_ID_P12` | The certificate and its private key as a `.p12`, base64-encoded |
| `DEVELOPER_ID_P12_PASSWORD` | The `.p12`'s export password |
| `DEVELOPER_ID_PROFILE` | The Developer ID provisioning profile, base64-encoded |
| `NOTARY_KEY` | An App Store Connect API key (`.p8` file content), Developer role |
| `NOTARY_KEY_ID` | That key's ID |
| `NOTARY_ISSUER_ID` | The issuer ID shown above the team keys |

```sh
base64 -i DeveloperID.p12 | gh secret set DEVELOPER_ID_P12
gh secret set DEVELOPER_ID_P12_PASSWORD
base64 -i JellyJelly_Developer_ID.provisionprofile | gh secret set DEVELOPER_ID_PROFILE
gh secret set NOTARY_KEY < AuthKey_XXXXXXXXXX.p8
gh secret set NOTARY_KEY_ID
gh secret set NOTARY_ISSUER_ID
```

The API key is created in App Store Connect under Users and Access → Integrations → Team Keys. `gh secret set` without input asks for the value.

Updates are signed with an EdDSA key. The public key is `SUPublicEDKey` in `Info.plist`. The private key lives in the login keychain under the account `jellyjelly` and in the `SPARKLE_PRIVATE_KEY` repository secret. To set the secret from the keychain, run this after a build has resolved the Sparkle package:

```sh
build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys --account jellyjelly -x sparkle-key.txt
gh secret set SPARKLE_PRIVATE_KEY < sparkle-key.txt
rm sparkle-key.txt
```

Back up the private key. Without it, existing installations can't verify new updates.

### iOS and tvOS

The same tag also releases the iOS and Apple TV apps, through Xcode Cloud. Its workflow archives the `JellyJelly iOS` and `JellyJelly tvOS` schemes and uploads the builds to App Store Connect, where it goes to TestFlight; it's submitted for review in App Store Connect. The Apple Watch app is part of the iOS app's archive, so it's released along with it.

Since the Xcode project isn't in the repository, [`ci_scripts/ci_post_clone.sh`](ci_scripts/ci_post_clone.sh) prepares each build: it sets the version from the tag, uses Xcode Cloud's build number as `CURRENT_PROJECT_VERSION`, and generates the project with XcodeGen. Xcode Cloud doesn't resolve Swift packages itself, so the project's `Package.resolved` is committed; commit it again whenever a package changes. The tag message becomes the "What to Test" notes in TestFlight.

All apps use the bundle identifier `com.kittmedia.JellyJelly`, except for the Apple Watch app, which comes with the iOS app as `com.kittmedia.JellyJelly.watchkitapp`. The Apple TV app's Top Shelf extension has its own, `com.kittmedia.JellyJelly.TopShelf`. Both App IDs need the App Groups capability with the group `group.com.kittmedia.JellyJelly`, through which the app passes Home's rows to the extension; Xcode registers both App IDs, the capability, and the group the first time it signs the tvOS app with automatic signing. The app's and the Apple Watch app's App IDs also need iCloud, for syncing the settings: every app names the same key-value store, `$(TeamIdentifierPrefix)com.kittmedia.JellyJelly`, so the watch shares it too. Mac versions before it used `media.kitt.JellyJelly`; their settings are copied over on the first launch after updating. The workflow itself lives in App Store Connect. To set it up again, open the generated project in Xcode, choose Integrate → Create Workflow, and configure:

- **Start condition:** tag changes, for tags beginning with `v`
- **Environment:** the Xcode version from `project.yml`
- **Actions:** archive the `JellyJelly iOS` scheme for iOS and the `JellyJelly tvOS` scheme for tvOS, each with App Store Connect as the distribution preparation
- **Post-action:** TestFlight internal testing

## Apple TV

The Apple TV app shares its pages with the Mac and iOS apps, drawn larger so they read from the couch. The sections are tabs at the top, with Now Playing as a tab of its own while music or an audiobook plays. Pressing and holding Select on an item opens the menu with what the Mac has on right-click, like marking as watched or adding to favorites.

With JellyJelly in the top row of the Home Screen, the Top Shelf above it shows Continue and Next Up from Home, with how far each item was played. Selecting an item, or pressing Play on it, opens JellyJelly and continues it where you left off. The Top Shelf shows what Home showed the last time JellyJelly was open and could reach the server, so progress from other devices shows up there after JellyJelly is opened again. Before the first sign-in and after signing out, it shows the app's Top Shelf image.

In the player, the remote works like in Apple's own apps, with the click ring as well as with the first Siri Remote's touch surface:

- Click the middle to play or pause, or to skip the intro or play what's next when one is offered.
- Click the left or right to skip back or forward, by the seconds set in Settings. Skipping back shows subtitles until the video is back where it was, for up to three skips.
- Hold the left or right to rewind or fast-forward. Click the same side again for 2×, 3× and 4×, or the other side to turn around, and press Play/Pause to play from there.
- While paused, swipe left or right to move along the timeline, or circle the click ring to move more finely. Play/Pause or a click plays from there, and Menu goes back to where the video was.
- Rest a finger on the surface, or click up, to show the controls. Swipe down to reach the buttons; between them, the click ring moves the focus, while the first Siri Remote's left and right still skip.
- Menu hides the controls, then closes the player.

Like on iOS, AVPlayer plays everything, so files it can't decode need Settings → Playback → Allow server transcoding. The Apple TV has no downloads, as tvOS may delete any file an app keeps.

## Apple Watch

The Apple Watch app plays music and audiobooks: playlists, albums, artists, and favorite songs, every audiobook library, and Continue with the albums, playlists, and audiobooks played last. Lists of albums, artists, songs, and audiobooks can be searched by dictating or scribbling. Now Playing shows the system's controls, whose Digital Crown sets the volume; swiping up shows the queue or a book's chapters, and the options: speed, skipping chapters, shuffle, repeat, the favorite, and the sleep timer. The watch plays through Bluetooth headphones or speakers and asks for them when nothing is connected.

Albums, playlists, and audiobooks download to the watch, so they play without the iPhone or the internet. The system downloads them in the background, also while the app isn't open, and progress made offline is synced like on the other devices. Downloads always keep the original file; streaming is AAC at 256 kbps by default, as the watch's connection is slow and often goes through the iPhone (Settings → Streaming quality).

The watch signs in with a session of its own, so it works without the iPhone afterwards. With JellyJelly signed in on the iPhone, "Sign In with iPhone" signs in to the same server without typing: the watch shows a Quick Connect code, which the iPhone approves. This needs Quick Connect, which is on by default in Jellyfin. Otherwise, enter the server address, then approve the code in another Jellyfin app, or sign in with a username and password.

## YouTube libraries

Libraries with "YouTube" in their name are detected automatically. To choose them explicitly, go to Settings → YouTube.

## Keyboard shortcuts (player)

| Keys | Action |
|---|---|
| Space / K | Play/pause |
| ← / → (⇧ for 1 min) | Skip 10 seconds |
| ↑ / ↓ | Volume |
| F, double-click | Full screen |
| P (⌥⌘P anywhere) | Picture in picture |
| I | Stats |
| C | Cycle subtitles |
| [ / ] / = | Speed down/up/reset |
| S or Return | Skip segment |
| N | Next video |
| Esc | Leave full screen or picture in picture, then close |

## Keyboard shortcuts (music)

| Keys | Action |
|---|---|
| Space | Play/pause |
| ⌘← / ⌘→ | Previous/next song |
| ⌘↑ / ⌘↓ | Volume |
| ⌘P | Show or hide Now Playing |
| ⇧⌘L | Lyrics |
| ⌘5 – ⌘9 | Listen Now, Albums, Artists, Songs, Playlists |
