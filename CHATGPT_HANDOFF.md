# Spotify Hub project handoff for ChatGPT

Updated November 30, 2026. Spotify Hub is a native macOS menu-bar player in the `vibecode_test` workspace. The original four milestones are implemented. A later animation pass added a capsule-shaped transition, and the standalone prototype has streamed audio on this Mac with Spotify Desktop fully quit. The installed Release copy is registered to open at login. Standalone remains an opt-in mode.

## Run and maintain the app

Requires macOS 26 or later and Swift 6.2 or later with a macOS 26+ SDK. The installed launch-at-login copy is at `~/Applications/Spotify Hub.app`. Its entry was verified under **System Settings → General → Login Items & Extensions → Open at Login**. A fresh sign-in was outside that verification.

For development, quit the running hub from its waveform menu, then build and launch from the workspace root.

```sh
sh Scripts/bundle.sh && open ".build/Spotify Hub.app"
```

The script builds and ad-hoc signs the workspace bundle. After a tested update, replace the installed copy at the same Applications path to deploy it for future logins. Avoid running both copies in parallel.

## Features and playback modes

- A transparent, nonactivating AppKit panel hosts native SwiftUI Liquid Glass. The 48-point circle expands to a 340 × 200-point player. The panel stretches horizontally into a shallow capsule before gaining height. The glyph fades and moves away, controls enter at natural size, and closing settles faster. The layout selects a growth direction with room on screen and preserves spring velocity on reversal. Reduce Motion uses an immediate transition.
- The player supports click and hover, keyboard navigation, Escape, and a saved drag position. It shows track metadata and artwork, previous and next, Play/Pause, a 0–100% volume slider, and mute with restoration of the prior audible level.
- The playlist picker stores labeled Spotify links or URIs locally. Pins can be edited or removed and survive relaunch. Choose **Play** to start a pin in its playlist context, or **Open in Spotify** to open the playlist separately.
- **Connect Spotify Desktop** uses Apple Events against an already-running Spotify app. The hub polls only while visible. Explicit Play and Pause commands keep the optimistic button state until Spotify confirms the change, fixing the flicker from the former 180 ms read.
- **Standalone Playback (Experimental)** loads the official Web Playback SDK in a small WKWebView and targets its own Spotify Connect device. Use the menu item to make this mode persist across launches. A one-off launch with `--args --standalone-diagnostics` selects standalone for that session. The app supports demo playback as a separate mode.

## Standalone authorization and fixes

Use the Spotify Developer Dashboard with **Web API** and **Web Playback SDK** selected and register the exact redirect URI `http://127.0.0.1:8765/callback`. Enter the app’s Client ID under **Authorize Spotify** and use the Premium account in the system browser. This Mac completed that authorization during testing. The loopback listener binds to 127.0.0.1 and checks OAuth state. The app uses PKCE and stores refresh credentials in Keychain. The WebView receives the current access token. An ad-hoc rebuild can trigger a macOS Keychain access prompt.

The embedded SDK loads a frame from `sdk.scdn.co`. Adding that origin to the page’s frame policy fixed stalled Connect registration. Spotify sometimes returned HTTP 503 before the device started playback. The hub now waits for the device to confirm playback and the requested playlist context before reporting an ambiguous gateway response as a failure. If activation is blocked, the **Embedded Player Diagnostics** window provides an **Enable audio** button for a real click inside the WebView.

## Verification and measurements

Verified on macOS 27.2.1 with the signed local Release build and Spotify Desktop 1.3.11.2657.

- **Desktop playback** verified metadata and artwork, track changes, volume and mute restoration, pin creation and editing, playlist context, and recovery after Spotify quit and reopened. Four diagnostic pauses reproduced the delayed state read, and four live play/pause cycles passed after the flicker fix.
- **Animation** verified click-to-open, repeated open and close, demo controls, picker, and Escape. A geometry check passed at all four corners. Warm opens took 333–350 ms and closes took 267 ms. The cold open took 401 ms with a 113 ms maximum timer gap. These are application timer readings. A short collapsed demo sample showed 24 MB in `top` and 0.0% CPU.
- **Standalone playback** verified Connect registration, playback of the Evo Yur pin, Next, Pause, mute and volume restoration, and playback after relaunch with saved authorization. Core Audio identified WebKit as the audio output process while the hub was collapsed and no Spotify Desktop process was running.

| Short Release RSS snapshot | Standalone with WebKit helpers | Desktop with Spotify helpers and hub | Difference |
|---|---:|---:|---:|
| Playing, panel open | 139.4 MiB | 746.0 MiB | 606.6 MiB lower (81%) |
| Paused, panel collapsed | 117.7 MiB | 573.7 MiB | 456.0 MiB lower (79%) |

Samples included the observed content, GPU, and network helpers. Summed RSS can count shared pages more than once. Paused CPU was low in short samples in both modes. Click-to-audio latency was unmeasured.

## Remaining checks

- Confirm playback with **Hide Hub** as well as collapse, and repeat the standalone tests across a fresh login and authorization refresh. Verify actual login launch and the selected playback mode after that launch.
- Repeat the memory comparison with longer matched sampling windows and measure click-to-audio latency before changing the default.
- Profile the cold expansion gap before adding prewarming. Verify rapid pointer reversals, drag and anchor restoration, click-through, foreground focus, multiple displays and Spaces, and live glass over varying backgrounds. Check Reduce Motion and Reduce Transparency on-device.

## Code map

- `HubPanel.swift` manages the native panel, pointer and keyboard input, drag, and spring. `HubPresentation.swift` calculates coordinated frame and glass geometry. `HubView.swift` renders the player and playlist picker.
- `Playback.swift` owns playback mode, optimistic state, command serialization, and refresh. `SpotifyClient.swift` implements Apple Events. `EmbeddedSpotify.swift` implements WebKit and device-targeted playback.
- `SpotifyAuthorization.swift` implements PKCE, token refresh, and Keychain. `SpotifyLoopback.swift` serves the callback and trusted player page. `SpotifyPlayerPage.swift` implements the SDK bridge.
- `PinnedPlaylist.swift` validates saved pins and `TrackArtwork.swift` caches artwork. `SpotifyHub.swift` owns the menu-bar entry points. `Scripts/bundle.sh` builds and signs the local app.
