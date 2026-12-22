# Listener — iPad Wi-Fi Speaker Dock

## What It Does
**Listener** is a native iPadOS (15.0+) app that turns an older iPad (such as an iPad Air 2) into a **wireless Wi-Fi speaker dock**. Once installed, simply open the app to put the iPad into standby mode and receive audio wirelessly from Windows PCs or Android phones—no cables or terminal sessions required.

## How It Works
1. **Local Audio Server on iPad (`AudioStreamServer.swift`):** On launch, the app starts a local TCP server on port `50005` using Apple's built-in `Network.framework` (`NWListener`) and displays the iPad's local Wi-Fi IP address (`en0`) directly on screen.
2. **Real-Time Audio Streaming:** A sender (Windows PC or the Android **Listener Sender** app) captures system audio and streams raw **16-bit Little-Endian PCM, 48 kHz, Stereo** audio over TCP (`TCP_NODELAY`) for low latency.
3. **Low-Latency Playback & Background Audio:** The iPad converts incoming PCM chunks into `AVAudioPCMBuffer` and plays them in real time through `AVAudioEngine`. A bounded buffer queue prevents latency drift, and `UIBackgroundModes (audio)` keeps audio playing even when the screen is locked.
4. **No-Mac Build Pipeline:** The included GitHub Actions workflow (`.github/workflows/build.yml`) runs on `macos-latest` with `xcodegen` to compile an unsigned `Listener.ipa` ready for jailbroken or TrollStore devices.

## Package Contents
- `project.yml` & `Sources/` — Swift source code for the **Listener** app (SwiftUI, `Network.framework`, `AVFoundation`).
- `.github/workflows/build.yml` — GitHub Actions workflow to build `Listener.ipa`.
- `windows_sender/` — Python script to capture and stream Windows system audio via WASAPI Loopback.

## Build `.ipa` via GitHub CLI (`gh`)
Extract the archive to a local folder (make sure `project.yml`, `Sources/`, and `.github/` are at the root), then run:
```bash
git init
git add .
git commit -m "Initial commit Listener iPad"
git branch -M main
gh repo create listener-ipad --public --source=. --remote=origin --push
gh run watch
gh run download --name Listener-iPadOS-IPA
```

## Install on iPad (iPadOS 15 Jailbreak)
- **Recommended (TrollStore):** Transfer `Listener.ipa` to your iPad and open/share it in **TrollStore** for permanent signing (persists across reboots).
- **Alternative (Filza + AppSync Unified):** Make sure **AppSync Unified** is installed, then tap `Listener.ipa` in Filza and choose **Install**.

## Usage
1. Connect your iPad and sender device to the **same Wi-Fi network**.
2. Open **Listener** on your iPad and tap **Allow** when prompted for *Local Network* access.
3. Note the IP address displayed on screen (e.g., `192.168.1.15`).
4. **From Windows:** Open a terminal inside `windows_sender` and run:
   ```bash
   pip install -r requirements.txt
   python sender.py 192.168.1.15
   ```
5. **From Android:** Open the companion **Listener Sender** app and enter the same iPad IP address.
