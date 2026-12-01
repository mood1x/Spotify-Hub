enum SpotifyPlayerPage {
    static let html = """
    <!doctype html><html lang="en"><meta charset="utf-8">
    <title>Spotify Hub Embedded Player</title>
    <style>:root{color-scheme:light dark}body{font:15px system-ui;margin:24px}
    button{font:inherit;padding:8px 12px}#status{overflow-wrap:anywhere}</style>
    <h1>Embedded Player</h1>
    <p id="status" role="status">Loading Spotify Web Playback SDK…</p>
    <p id="capabilities"></p>
    <button id="activate" disabled>Enable audio</button>
    <script src="PLAYER_SCRIPT"></script>
    <script src="https://sdk.scdn.co/spotify-player.js" defer></script></html>
    """

    static let script = """
    "use strict";
    const statusNode = document.getElementById("status");
    const enable = document.getElementById("activate");
    const bridge = window.webkit.messageHandlers.spotify;
    const tell = (type, value = "") => bridge.postMessage({type, value});
    const show = (type, value) => { statusNode.textContent = value; tell(type, value); };
    let player, tokenValue, tokenRequests = [];
    window.hubToken = token => {
        tokenValue = token;
        for (const callback of tokenRequests.splice(0)) callback(token);
    };
    const loadDeadline = setTimeout(() => show("initialization_error", "Spotify SDK did not load in WKWebView."), 12000);
    window.onSpotifyWebPlaybackSDKReady = () => {
        clearTimeout(loadDeadline);
        show("sdk", "Spotify Web Playback SDK loaded. Authorize your account to register a device.");
        const eme = !!navigator.requestMediaKeySystemAccess;
        const capability = "Secure context: " + window.isSecureContext + ". Encrypted Media Extensions API: " + eme + ".";
        document.getElementById("capabilities").textContent = capability;
        tell("diagnostic", capability);
    };
    window.hubConnect = async () => {
        if (player) player.disconnect();
        tokenRequests = [];
        player = new Spotify.Player({
            name: "Spotify Hub (Embedded)",
            volume: 0.65,
            getOAuthToken: callback => {
                if (tokenValue) { callback(tokenValue); tokenValue = null; }
                else { tokenRequests.push(callback); tell("token"); }
            }
        });
        for (const kind of ["initialization_error", "authentication_error", "account_error", "playback_error"]) {
            player.addListener(kind, ({message}) => show(kind, String(message || kind)));
        }
        player.addListener("autoplay_failed", () => show("autoplay_failed", "Playback was blocked. Click Enable audio here, then retry in the hub."));
        player.addListener("ready", ({device_id}) => {
            enable.disabled = false;
            statusNode.textContent = "Spotify Connect device ready.";
            tell("ready", device_id);
        });
        player.addListener("not_ready", ({device_id}) => {
            enable.disabled = true;
            show("not_ready", "Spotify Connect device is offline.");
        });
        player.addListener("player_state_changed", () => tell("changed"));
        const connected = await Promise.race([
            player.connect(),
            new Promise(resolve => setTimeout(() => resolve(false), 12000))
        ]);
        if (!connected) show("connect_timeout", "Spotify Connect registration did not complete.");

    };
    enable.addEventListener("click", async () => {
        try {
            await player.activateElement();
            show("activated", "Audio enabled. Return to the hub and start playback.");
        } catch (_) { show("autoplay_failed", "WKWebView could not activate Spotify audio."); }
    });
    window.hubAction = async (action, value, expectedTrack) => {
        switch (action) {
            case "activate": await player.activateElement(); break;
            case "pause": await player.pause(); break;
            case "resume": await player.resume(); break;
            case "next": await player.nextTrack(); break;
            case "previous": await player.previousTrack(); break;
            case "volume": await player.setVolume(value); break;
            case "seek": {
                const state = await player.getCurrentState();
                if (state?.track_window?.current_track?.uri !== expectedTrack ||
                    state?.disallows?.seeking === true || !(state.duration > 0)) return false;
                await player.seek(Math.min(state.duration - 1, Math.max(0, value)));
                return true;
            }
        }
    };
    window.hubSnapshot = async () => {
        const state = await player.getCurrentState();
        const track = state?.track_window?.current_track;
        return {
            playing: state ? !state.paused : false,
            position: state?.position ?? null,
            duration: state?.duration ?? null,
            canSeek: !!state && state.disallows?.seeking !== true && track?.type !== "ad",
            context: state?.context?.uri || "",
            uri: track?.uri || "",
            title: track?.name || "",
            artist: track?.artists?.map(artist => artist.name).join(", ") || "",
            artwork: track?.album?.images?.[0]?.url || "",
            volume: await player.getVolume()
        };
    };
    """
}
