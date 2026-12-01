# Spotify Hub

Spotify Hub is a native macOS menu-bar player that opens from a small floating waveform into a Liquid Glass panel. It supports Spotify Desktop and an experimental standalone player that can stream with Spotify Desktop quit.

## Features

- Track details, album artwork, playback controls, and Spotify volume with mute and restore.
- An expandable library for pinned playlists and Liked Songs. Liked Songs appears in the playlist list, and track views load more rows as you scroll.
- Playlist-level playback, track selection, and an **Open in Spotify** option for pins.
- A draggable panel that remembers its position, plus keyboard navigation and an Escape shortcut.

## Build and run

Requires macOS 26 or later, Swift 6.2 or later, and a macOS 26+ SDK.

From the repository root, run:

```sh
sh Scripts/bundle.sh
open ".build/Spotify Hub.app"
```

The script builds and ad-hoc signs the Release app. Click the floating waveform to open the player, or use the waveform icon in the menu bar. For launch at login, move the built app to a permanent Applications folder and add it under **System Settings → General → Login Items & Extensions → Open at Login**.

## Playback setup

**Spotify Desktop.** Open Spotify, then choose **Connect Spotify Desktop** from the hub’s menu. Approve macOS Automation access if prompted. You can also try the interface with demo playback.

**Standalone playback.** Follow the [standalone setup guide](README_STANDALONE.md) to configure your Spotify developer app, authorize the hub, and test playback with Spotify Desktop quit.

Choose **Pin Playlist** from the library or menu to save a Spotify playlist URL or URI. If Spotify consent predates Liked Songs support, authorize again to grant library access.

## Memory savings

In short Release-build samples on the same Mac, standalone playback used **79–81% less resident memory** than Spotify Desktop running alongside the hub.

| Playback state | Standalone hub + WebKit helpers | Spotify Desktop + helpers + hub | Memory saved |
| --- | ---: | ---: | ---: |
| Playing, panel open | 139.4 MiB | 746.0 MiB | 606.6 MiB (81%) |
| Paused, panel collapsed | 117.7 MiB | 573.7 MiB | 456.0 MiB (79%) |

These are summed resident set size (RSS) snapshots. Shared memory pages can be counted more than once, and usage can vary by Mac and session.

## Current limitations

Standalone playback was verified with Spotify Desktop quit. It remains opt-in. Spotify Development Mode limits which playlist track lists can be browsed. The hub offers playlist-level playback and **Open in Spotify** when a track list is unavailable. Liked Songs uses a queue of up to 50 loaded tracks from the selection. [Spotify playlist items documentation](https://developer.spotify.com/documentation/web-api/reference/get-playlists-items)

See [the project handoff](CHATGPT_HANDOFF.md) for implementation notes, performance measurements, and remaining QA.

## Package a release

`sh Scripts/release.sh --preview` builds a universal ZIP for Apple silicon and Intel Macs. The preview uses an ad-hoc signature and is intended for local packaging checks.

For external distribution, install a **Developer ID Application** signing identity in Keychain and create a notarization profile with `xcrun notarytool store-credentials spotify-hub-notary`. Then run:

```sh
SPOTIFY_HUB_SIGNING_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
SPOTIFY_HUB_NOTARY_PROFILE=spotify-hub-notary \
sh Scripts/release.sh
```

The script signs the app with Hardened Runtime, submits it to Apple, staples and validates the ticket, and writes the final ZIP to `.build/releases/`. Distribute the ZIP with the stapled app. Users unzip it, drag **Spotify Hub.app** to **Applications**, and launch it. Spotify account setup is described under [Playback setup](#playback-setup). [Apple notarization guide](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)

## Windows 11 port

The `windows-11-port` branch contains an initial Windows desktop app. On Windows 11 with the .NET 8 SDK installed, run this from the repository root:

```powershell
dotnet run --project Windows/SpotifyHub.Windows.csproj
```

Click the floating waveform or select **Open Player** from the notification area. The initial shell supports demo track navigation, play/pause, volume, mute and restore, dragging from the player title, and Escape to collapse. It uses the macOS hub's resting and expanded dimensions as a starting point.

Remaining parity work includes Spotify Desktop and standalone playback, Spotify authorization and diagnostics, the full demo and Spotify libraries, artwork, playlist pinning, position persistence across launches, the glass surface and animations, and Windows packaging. Windows builds and runtime behavior still need verification on Windows 11.
