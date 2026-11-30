# Spotify Hub project handoff for ChatGPT

Updated November 30, 2026. Spotify Hub is a native macOS menu-bar player built with SwiftUI, AppKit, and Liquid Glass. The desktop integration is working, and the opt-in standalone player has streamed audio with Spotify Desktop fully quit. The current library includes Liked Songs and pinned playlists in the same list.

## Repository and installed app

- The source is in the private [mood1x/Spotify-Hub repository](https://github.com/mood1x/Spotify-Hub). Before this handoff update, `main` was synchronized through commit `05206c9`, which added the measured memory comparison to the [README](README.md).
- On the test Mac, the installed bundle is `/Users/cadehanson/Applications/Spotify Hub.app`. It is registered under **System Settings → General → Login Items & Extensions → Open at Login**. Registration was verified, and launch after a fresh sign-in remains untested. The saved playback preference on this Mac is standalone.
- The installed bundle reports build 2 and passes strict code-signature verification. The Finder icon is the existing waveform in white on a black rounded-square background. `Resources/AppIcon.icns` is packaged by the build script.

## Build and run

Requires macOS 26 or later, Swift 6.2 or later, and a macOS 26+ SDK. Quit the running hub from its waveform menu before opening a development build.

```sh
sh Scripts/bundle.sh
open ".build/Spotify Hub.app"
```

The script builds and ad-hoc signs the Release app. To deploy a tested change at login, update the installed bundle at the same path in the user's Applications folder. The workspace bundle and the login-item bundle are separate copies.

## Current features

- **Floating player.** A transparent, nonactivating AppKit panel hosts native SwiftUI Liquid Glass. The 48-point resting circle stretches into a shallow capsule before settling into a 340 × 200-point player. The panel supports hover and click, keyboard navigation, Escape, and a saved drag position. Reduce Motion uses an immediate transition.
- **Library.** Opening the library animates the panel down to 420 points tall when space allows. The top edge stays in place when there is room below. Closing returns to 200 points. Close and Back share the top-left header position across the library and track views. Playback controls remain visible in the standalone library.
- **Playlist browsing.** Liked Songs is the first row alongside editable, locally saved playlist pins. Track views load more rows as the user scrolls, support refresh and keyboard selection, and mark the current track. Pin-level **Play Playlist** and **Open in Spotify** are available separately. On supported pins, track selection sends Spotify the playlist context and the row's original offset, including offsets occupied by duplicate or unavailable tracks.
- **Desktop playback.** **Connect Spotify Desktop** uses Apple Events against an already-running Spotify app. The hub polls only while visible. Explicit Play and Pause requests wait for Spotify to confirm the change, fixing a button flicker caused by the previous 180 ms state check.
- **Standalone playback.** **Standalone Playback (Experimental)** embeds the official Spotify Web Playback SDK in WKWebView and targets its own Spotify Connect device. The menu choice persists across launches. The diagnostic flag `--args --standalone-diagnostics` selects this mode for one launch. Track details, artwork, transport, volume, and mute with restoration of the previous audible level are available. The app also has a demo mode.

## Standalone authorization and recovery

In the Spotify Developer Dashboard, select **Web API** and **Web Playback SDK** and register `http://127.0.0.1:8765/callback` exactly. Choose **Authorize Spotify** in the hub, enter the Client ID, and grant access in the system browser with a Premium account. Liked Songs requires `user-library-read`. Older grants need one additional consent. The app checks OAuth state, uses PKCE, stores refresh credentials in Keychain, and supplies the embedded page with the current access token. Ad-hoc rebuilds can trigger a macOS Keychain prompt.

The SDK requires its frame from `sdk.scdn.co`. Allowing that frame fixed stalled Connect registration. Spotify sometimes returned HTTP 503 before playback started. The client now checks device playback, playlist context, and the expected track where applicable before surfacing an ambiguous gateway failure. Reauthorization preserves a registered device while refreshing library access. If autoplay is blocked, try **Embedded Player Diagnostics → Enable audio**.

## Verified results and limitations

Release tests ran on macOS 27.2.1 with Spotify Desktop 1.3.11.2657 used for the desktop comparison.

- **Desktop.** Verified metadata, artwork, track changes, volume, mute restoration, and recovery after Spotify quit and reopened. Four diagnostic pauses reproduced the old delayed read. Four live play/pause cycles passed after the fix.
- **Standalone.** Verified Connect registration, pinned playlist playback, Next, Pause, mute restoration, and playback after relaunch with saved authorization. Core Audio showed WebKit producing audio while the panel was collapsed and the Spotify Desktop process was absent.
- **Library.** With Spotify Desktop quit, passed pagination beyond page one in an owned pin and Liked Songs, track selection, and Next. Confirmed saved-track order for Liked Songs and playlist context for pin selection. Verified the scope-upgrade prompt and subsequent access. Fixtures covered duplicate offsets and local or unavailable entries. A temporary third-party pin returned HTTP 404 for track listing, and **Play Playlist** still produced audio. Collaborative playlists and large-library performance remain untested.
- **Library layout.** Verified the 200- and 420-point states in the Release build. One sampled library open took 325 ms and close took 251 ms. Verified Liked Songs and the top-left Close button in the installed build.
- **Animation.** The earlier circle-to-player geometry check passed at all four corners. Warm opens took 333–350 ms and closes took 267 ms. One cold open took 401 ms with a 113 ms maximum timer gap. These are application timer readings. Use `--args --measure-animation` to reproduce them.

Spotify Development Mode restricts track listings to playlists the signed-in user owns or collaborates on. The interface distinguishes insufficient consent, expired authorization, rate limiting, and playlist access errors. Liked Songs queues up to 50 **already loaded** playable tracks from the selection. Scrolling can reach additional pages. Continuous playback beyond the submitted batch is unverified.

| Short Release RSS snapshot | Standalone with WebKit helpers | Desktop with Spotify helpers and hub | Memory saved |
| --- | ---: | ---: | ---: |
| Playing, panel open | 139.4 MiB | 746.0 MiB | 606.6 MiB (81%) |
| Paused, panel collapsed | 117.7 MiB | 573.7 MiB | 456.0 MiB (79%) |

The same-Mac snapshots included the observed content, GPU, and network helpers. Summed resident set size can count shared pages more than once. Paused CPU was low in both modes during short samples. Click-to-audio latency was unmeasured.

## Recommended next steps

1. **Verify the installed login flow.** Test a fresh macOS sign-in, saved standalone mode, token refresh, and playback with **Hide Hub** as well as collapse. If repeated update prompts are disruptive, evaluate a consistent signing identity for the installed bundle.
2. **Finish library QA.** Test a collaborative playlist, rapid switching during in-flight page fetches, refresh after adding a like, and scrolling through a large collection. Exercise expired authorization and rate-limit recovery against controlled responses. Check what happens at the end of a Liked Songs batch before considering continuous queueing.
3. **Profile animation and desktop behavior.** Investigate cold-open timer gaps before adding prewarming. Verify rapid reversals, foreground focus, click-through, drag and anchor restoration, and behavior across displays and Spaces. Check live glass, Reduce Motion, and Reduce Transparency on-device.
4. **Repeat the performance comparison before changing the default.** Use longer matched sampling windows for the same playlist and panel state, record click-to-audio latency, and account for shared helpers.

## Code map

- `HubPanel.swift`, `HubPresentation.swift`, and `HubView.swift` handle the floating panel, animation geometry, controls, and library UI.
- `Playback.swift` owns mode selection, optimistic state, command serialization, refresh, and library pagination. `SpotifyLibrary.swift` decodes collections and defines playback payloads.
- `SpotifyClient.swift` implements Apple Events. `EmbeddedSpotify.swift` implements WebKit, library reads, and device-targeted playback.
- `SpotifyAuthorization.swift`, `SpotifyLoopback.swift`, and `SpotifyPlayerPage.swift` handle authorization, the callback server, and the SDK bridge.
- `PinnedPlaylist.swift` validates pins. `TrackArtwork.swift` caches artwork. `SpotifyHub.swift` owns the menu-bar entry points. `Scripts/bundle.sh` packages and signs the app.
