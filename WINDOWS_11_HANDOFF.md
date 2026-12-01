# Spotify Hub Windows 11 handoff

Pass this file to Codex on the Windows 11 PC and open the cloned Spotify Hub repository as the project.

## Goal

Port Spotify Hub to Windows 11 with the same features, interactions, and appearance as the macOS app. Use the Swift implementation as the reference. Make Windows changes on `windows-11-port`.

## Starting point

- Repository: `https://github.com/mood1x/Spotify-Hub.git`
- Branch: `windows-11-port`
- Prototype commit: `ade7686` (Start Windows 11 port with WPF player shell)
- Windows project: `Windows/SpotifyHub.Windows.csproj` (WPF, .NET 8)
- macOS reference: `Sources/SpotifyHub/`, `README.md`, and `README_STANDALONE.md`

The prototype implements a 48 × 48 floating waveform, a 340 × 200 expanded panel, notification-area controls, title-bar dragging, Escape to collapse, and demo track navigation, play/pause, volume, and mute/restore. Demo controls update local state. The macOS Swift build passed and the Windows project and XAML files passed XML validation on the Mac. Windows compilation, launch, and visuals have yet to be verified.

## First Windows session

Use PowerShell with Git and the .NET 8 SDK installed. For a fresh checkout, run:

```powershell
git clone --branch windows-11-port https://github.com/mood1x/Spotify-Hub.git
cd Spotify-Hub
```

If the repo is already cloned, use the existing checkout and confirm that `windows-11-port` is selected. From the repository root, run:

```powershell
dotnet --list-sdks
git log -1 --oneline
dotnet build Windows/SpotifyHub.Windows.csproj
dotnet run --project Windows/SpotifyHub.Windows.csproj --no-build
```

1. Record and fix any build or launch errors, then rerun the commands.
2. Click the waveform to open the panel. Press Escape and reopen it from **Open Player** in the notification area. Check **Hide Hub**, **Show Hub**, and **Quit Spotify Hub**.
3. Drag the panel by its title. Verify that it stays usable after collapsing and reopening. Check positioning at the Windows display scaling in use.
4. Try previous and next, play and pause, and changing the volume. Confirm that mute drops the volume to zero and unmute restores the previous level.
5. Report the commit tested, the Windows architecture and display scaling, what passed, and any errors or visual differences. Capture a screenshot if possible.

## Remaining parity work

- Spotify Desktop controls and standalone playback, including Spotify authorization and embedded player diagnostics.
- The full demo library, pinned playlists, Liked Songs, paginated tracks, and playlist or track playback.
- Album artwork, saved panel position, keyboard navigation, hover behavior, glass styling, and expand/collapse animations.
- Windows packaging and verification on the Windows architectures we plan to distribute for.

For layout and interaction, start with `HubView.swift`, `HubPresentation.swift`, and `HubPanel.swift`. For playback and library behavior, start with `Playback.swift`, `SpotifyClient.swift`, `EmbeddedSpotify.swift`, and `SpotifyLibrary.swift` under `Sources/SpotifyHub/`.
