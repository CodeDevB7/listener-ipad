# Listener v2.0 — iPad Wi-Fi Smart Speaker Dock

## What It Does
**Listener** is a native iPadOS (15.0+) app that turns an older iPad (such as an iPad Air 2) into a **wireless Wi-Fi smart speaker dock** with auto-discovery, a 5-band Equalizer, a StandBy-style digital clock with live spectrum visualizer, Night Mode, remote volume/EQ control, and bandwidth-saving compression.

## How It Works
1. **Bonjour / mDNS Auto-Discovery:** Advertises `_listenerspeaker._tcp` over local Wi-Fi so Android and Windows senders find the iPad automatically without typing IP addresses.
2. **Dual-Mode Audio Receiver (Port `50005`):** Accepts either **Lossless PCM** (`PCM1`, 48 kHz Stereo 16-bit, ~1.5 Mbps) or **Bandwidth Saver IMA ADPCM 4:1** (`ADP1`, ~384 kbps) over TCP (`TCP_NODELAY`) and remains backward compatible with raw PCM streams.
3. **5-Band EQ & Live Visualizer (`AVAudioEngine`):** Routes audio through `AVAudioUnitEQ` (60 Hz, 230 Hz, 910 Hz, 3.6 kHz, 12 kHz) with built-in presets (*Flat, Bass Boost, Vocal, Warm, Treble*) and computes a real-time 16-bar frequency spectrum.
4. **Remote Control API (Port `50006`):** Runs a lightweight local HTTP server (`GET /status` and `GET /set?volume=&muted=&preset=`) so Android and Windows senders can adjust iPad volume, mute, and EQ remotely.
5. **Smart Dock & Background Audio:** Features a large digital clock, Night Mode screen dimming, and `UIBackgroundModes (audio)` so playback continues even with the screen off.

## Build & Release via GitHub CLI (`gh`)
Push to `main` to build an artifact, or push a version tag (`v2.0.0`) to automatically publish `Listener.ipa` to **GitHub Releases**:
```bash
git add .
git commit -m "Upgrade Listener to v2.0"
git push
git tag v2.0.0
git push origin v2.0.0
gh run watch
```
