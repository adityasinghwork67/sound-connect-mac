# Sound Connect for Sony (macOS)

An unofficial, open-source **macOS menu bar companion app** for Sony earbuds and headphones—built with SwiftUI and Sony's V2 Bluetooth RFCOMM protocol (`956C7B26-D49A-4BA8-B03F-B17D393CB6E2`).

> **Disclaimer:** This project is an independent, community-built macOS utility and is **not** affiliated with, sponsored by, or endorsed by Sony Corporation.

## Features (v0.2 — Live RFCOMM Sync)
- **Native macOS menu bar UI** built with SwiftUI (`MenuBarExtra`)
- **Automatic Sony device discovery** via `IOBluetooth` paired devices & SDP service lookup
- **Live Sony V2 RFCOMM telemetry** (Stop-and-Wait ARQ framing, byte escaping, checksums, and per-frame ACKs):
  - **Individual battery levels:** Left earbud, Right earbud, and Charging Case (with charging indicators)
  - **macOS Bluetooth battery fallback:** Combined battery & firmware version via `pmset` / `system_profiler`
  - **Bidirectional Ambient Sound Control:** Switch **Ambient Sound** (level 1–20 + **Voice Focus**) and **Off** directly from the menu bar, and automatically sync when pressing the physical earbud button (1.5s auto-sync + `0x69 0x17` notification handling)
  - **Live DSEE Upscaling (`0xE6/0xE7/0xE8/0xE9 0x01`)** & **Equalizer Presets (`0x56/0x57/0x58/0x59 0x00`)** over RFCOMM
- **Model-aware capability flags:** Hides unsupported controls (e.g., ANC & Speak-to-Chat on `WF-C510`) while keeping them available for supported models
- **Quick Connect / Disconnect** directly from the menu bar
- **Demo Mode** so anyone can launch and preview the full interface without earbuds paired

## Compatibility

### Tested & Verified
| Model | Status | Notes |
| :--- | :--- | :--- |
| **Sony WF-C510** | ✅ Verified (live on macOS) | L/R/Case battery, Ambient Sound (1–20 + Voice Focus) / Off, hardware button auto-sync, firmware v1.1.5 |

### Other Sony Models *(Coming Soon / Untested)*
Because this app dynamically discovers the **Sony V2 RFCOMM UUID (`956C7B26-D49A-4BA8-B03F-B17D393CB6E2`)**, other Sony V2 headsets and earbuds are expected to work partially or fully—dedicated per-model profiles and testing are **coming soon**:
- `WF-1000XM5` / `WF-1000XM4`
- `WH-1000XM5` / `WH-1000XM4`
- `WH-CH720N` / `ULT WEAR`
- `LinkBuds S` / `WF-C700N`

> More Sony headsets and earbuds will be added and verified in upcoming updates.

## Roadmap
- [x] Sony V2 RFCOMM transport, handshake, ACKs, and live L/R/Case battery telemetry
- [x] Bidirectional Ambient Sound / Off control + physical button auto-sync (`WF-C510`)
- [x] Live DSEE Upscaling & Equalizer preset RFCOMM commands
- [ ] Verified profiles for additional Sony headsets (`WH-1000XM4/XM5`, `WF-1000XM4/XM5`, `WF-C700N`, `LinkBuds S`)
- [ ] Global keyboard shortcut & Launch at Login toggle

## Requirements
- macOS 13.0 (Ventura) or later
- Swift 5.9+ (Xcode 15+ or Xcode Command Line Tools)

## Build & Run
```bash
git clone https://github.com/adityasinghwork67/sound-connect-mac.git
cd sound-connect-mac
swift build
swift run
```

## Install to `/Applications` (with App Icon)
```bash
./scripts/install_app.sh
```
This builds a Release binary, bundles `Resources/AppIcon.icns`, and installs **`/Applications/Sound Connect for Sony.app`** (menu-bar app via `LSUIElement = true`). To start it automatically when you log in, add it under **System Settings → General → Login Items**.

You can also open `Package.swift` directly in Xcode.

## Feedback & Contact
Have a suggestion, bug report, or want support added for your Sony earbud/headset model?

* Open an issue on GitHub, or
* Email me directly at **adityasinghwork67@gmail.com**

Pull requests are always welcome!

## License
MIT — see [LICENSE](LICENSE).
