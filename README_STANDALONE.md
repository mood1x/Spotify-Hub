# Set up standalone Spotify playback

Standalone mode streams Spotify audio directly from Spotify Hub using an embedded Web Playback SDK player. Spotify Desktop can stay quit. You need a Spotify Premium account, a Spotify developer app, and a running copy of Spotify Hub. To build the hub, follow the [main README](README.md#build-and-run). [Spotify Web Playback SDK setup](https://developer.spotify.com/documentation/web-playback-sdk/tutorials/getting-started)

## 1. Configure a Spotify developer app

Open the [Spotify Developer Dashboard](https://developer.spotify.com/dashboard) and create an app or open an existing one. Use these values when setting it up.

| Field | Value |
| --- | --- |
| App name | Spotify Hub |
| App description | Personal macOS Spotify player |
| APIs | Web API and Web Playback SDK |
| Redirect URI | `http://127.0.0.1:8765/callback` |

Save the settings and copy the **Client ID**. Spotify requires the redirect URI to match exactly. Keep the IP address, port, and path shown above. Spotify Hub uses the Client ID and PKCE for authorization. [Spotify redirect URI rules](https://developer.spotify.com/documentation/web-api/concepts/redirect_uri)

If the listening account differs from the developer app owner, add it to the app’s allowlist under **Users and Access** before authorizing. For a Development Mode app, its owner also needs an active Premium subscription. [Spotify quota modes](https://developer.spotify.com/documentation/web-api/concepts/quota-modes)

## 2. Authorize Spotify Hub

1. Open Spotify Hub and choose **Standalone Playback (Experimental)** from its waveform menu-bar icon.
2. Choose **Authorize Spotify** in the hub or **Authorize Spotify…** from the menu bar.
3. Paste the developer app’s **Client ID** and select **Open Browser**.
4. Sign in with the Premium account you want to listen with and approve the permissions. Keep Spotify Hub open so it can receive the callback.
5. Return to the hub and wait for the playback controls to become available.

Spotify Hub saves its standalone mode preference and stores the refresh credential in macOS Keychain. macOS may ask for Keychain access when you reopen an ad-hoc rebuilt copy of the app.

## 3. Test playback without Spotify Desktop

1. Quit Spotify Desktop with **Command-Q**.
2. Open the library in the hub and select a track from **Liked Songs**. You can also use **Pin Playlist** to paste a Spotify playlist link or URI, then choose **Play Playlist**.
3. Confirm that audio plays through your Mac. Try Pause and Next, then collapse the panel while a track is playing.

## Troubleshooting

- **Spotify rejects the redirect or the browser cannot reach the callback.** Check the exact Dashboard value and keep the hub open during consent. If the hub reports that port 8765 is busy, quit any second copy of the hub and try again.
- **The player is ready but audio is blocked.** Open **Embedded Player Diagnostics** from the waveform menu, click **Enable audio**, and try playback again.
- **Liked Songs asks for permission.** Choose **Authorize Spotify** again and approve the library-read scope (`user-library-read`). Liked Songs queues up to 50 loaded tracks from the selection. You can browse beyond the queued batch.
- **A playlist opens but its track list is unavailable.** Spotify Development Mode limits track listing to playlists you own or collaborate on. **Play Playlist** and **Open in Spotify** remain available in the hub where supported. [Spotify playlist items documentation](https://developer.spotify.com/documentation/web-api/reference/get-playlists-items)

To switch playback modes, choose **Connect Spotify Desktop** or **Use Demo Playback** from the waveform menu.
