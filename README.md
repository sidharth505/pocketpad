# PocketPad

Turn your Android phone into a low-latency wireless game controller for your Windows laptop — **no Python or coding required**.

## Quick Start (Normal Users)

1. **Download both files** from the latest release: **[PocketPad v0.1.0 Release](https://github.com/sidharth505/pocketpad/releases/tag/v0.1.0)**
   - **`PocketPad.exe`** (Windows PC Host)
   - **`PocketPad.apk`** (Android Controller App, Android 5.0+)
2. **Run `PocketPad.exe`** on your Windows laptop — the dashboard opens automatically in your browser with a QR code. *(Optional: install [ViGEmBus](https://github.com/nefarius/ViGEmBus/releases) once if you want Xbox 360 controller mode; Keyboard & Mouse mode works with zero extra drivers.)*
3. **Install `PocketPad.apk`** on your Android phone, open it, **scan the QR code** on your laptop screen, and play!

*(Keep your phone and laptop on the same Wi-Fi, or use USB tethering.)*

---

PocketPad streams controller state using a compact **20-byte Little-Endian binary UDP packet** (`<2sIBHhhhhBBB`) and pairs over **UDP discovery (`:55550`)**, **UDP input (`:55551`)**, and **HTTP/WebSocket (`:55552`)** for QR pairing, RTT ping telemetry, profile switching, and Xbox rumble haptics.

---

## Features

- **Virtual Xbox 360 Controller (XInput)** via `vgamepad` + **ViGEmBus** (works with Steam, EA FC/FIFA, Rocket League, emulators, etc.) with bidirectional rumble feedback to your phone.
- **Keyboard & Mouse Emulation** via Windows `SendInput` **hardware scan codes** (works with zero extra drivers, including WASD + smooth sub-pixel mouse aiming).
- **Native Multi-Touch Android App (`PocketPad.apk`)**:
  - Forced landscape, sticky immersive fullscreen, and wake lock.
  - Simultaneous multi-touch Xbox layout: dual analog sticks (with deadzone & radial clamp), 8-way D-Pad, ABXY cluster, LB/RB bumpers, LT/RT triggers (tap or vertical analog slide), Back/Start/Guide.
  - Auto-discovery over Wi-Fi LAN, in-app QR scanner, and manual IP entry (for USB tethering).
- **Local Web Dashboard (`http://127.0.0.1:55552`)**:
  - Pairing QR code, LAN IP & pairing URI, ViGEmBus/firewall status, live RTT pill, real-time SVG controller visualizer, and keybinding/profile editor.
- **500 ms Safety Watchdog & Lifecycle Reset**: Automatically releases all held inputs if Wi-Fi drops or the phone app is backgrounded.
- **Hardened for Shared Wi-Fi**:
  - The Web Dashboard and REST/Profile APIs (`/`, `/api/*`, `role=dashboard`) are restricted to `127.0.0.1` (`localhost`) only.
  - LAN discovery (`:55550`) never broadcasts the pairing token—pairing requires scanning the QR code or entering the 8-character token displayed on your laptop, with rate-limiting against brute force.
  - UDP input (`:55551`) only accepts packets from IPs with an active, token-authenticated phone WebSocket session.

---

## Project Structure

```text
.
├── PocketPad.apk        # Ready-to-install signed Android APK
├── PROTOCOL.md          # Network, 20-byte UDP packet, WS & REST specification
├── pc_host/             # Windows Python host server, backends, profiles, web dashboard & tests
│   ├── pocketpad/       # asyncio server, protocol, Xbox & KBM SendInput backends, profile manager
│   ├── profiles/        # xbox_default.json, kbm_fps.json, kbm_platformer.json
│   ├── web/             # Local web dashboard (index.html, styles.css, app.js)
│   ├── tests/           # pytest unit & integration tests
│   ├── run.py           # Host entry point
│   └── setup_firewall.ps1
├── android_apk/         # Native Android (Java + Gradle) source used to build PocketPad.apk
└── mobile_app/          # Alternative Flutter source project
```

---

## How to Set Up & Play

### Running from Source (Developers)

If you prefer running from Python source instead of `PocketPad.exe`:

1. **Install Python 3.10+** (if not already installed).
2. *(Recommended for Xbox 360 mode)* Install the open-source **[ViGEmBus](https://github.com/nefarius/ViGEmBus/releases)** driver once on Windows so games recognize your phone as an Xbox 360 controller. *(Keyboard & Mouse mode works without any driver.)*
3. Create a virtual environment and install dependencies:
   ```powershell
   cd pc_host
   python -m venv .venv
   .\.venv\Scripts\pip.exe install -r requirements.txt
   ```
4. Start the host server:
   ```powershell
   .\.venv\Scripts\python.exe run.py
   ```
   The dashboard opens automatically at `http://127.0.0.1:55552`.
5. Build a standalone single-file `PocketPad.exe`:
   ```powershell
   cd pc_host
   .\build_exe.ps1
   ```
6. *(If your phone cannot reach the laptop over Wi-Fi)* Run the firewall script once in an **Administrator** PowerShell to allow UDP `55550`/`55551` and TCP `55552`:
   ```powershell
   cd pc_host
   .\setup_firewall.ps1
   ```

#### Optional: One-Click Desktop Launcher (`.bat`)
Create `Start_PocketPad.bat` inside the root project folder (next to `pc_host`):
```bat
@echo off
title PocketPad PC Host
cd /d "%~dp0pc_host"
".venv\Scripts\python.exe" run.py
pause
```
Right-click `Start_PocketPad.bat` → **Send to** → **Desktop (create shortcut)** (and optionally pick a controller icon under **Properties → Change Icon**).

---

### 2. Android Phone Setup

1. **[Download PocketPad.apk](https://github.com/sidharth505/pocketpad/raw/main/PocketPad.apk)** directly on your Android phone and tap it to install (allow *Install unknown apps* if prompted), **or** install from your PC via USB debugging:
   ```powershell
   adb install -r PocketPad.apk
   ```
2. Connect your phone and laptop to the **same Wi-Fi** (or use **USB tethering**).
3. Open **PocketPad** on your phone:
   - Tap your auto-discovered laptop in the list, **or**
   - Tap **Scan QR Code** and scan the QR shown on `http://127.0.0.1:55552`, **or**
   - Enter your laptop's IP, ports (`55551` / `55552`), and pairing token manually.
4. Pick a profile from the phone HUD or dashboard:
   - `xbox_default` — Virtual Xbox 360 gamepad
   - `kbm_fps` — Left stick `WASD`, right stick mouse aim, triggers click
   - `kbm_platformer` — Arrow keys & action bindings
   - Or create/customize your own profile in the web dashboard.

---

## Development & Tests

- **PC Host Tests**:
  ```powershell
  cd pc_host
  .\.venv\Scripts\python.exe -m pytest tests -v
  ```
- **Building the Android APK (`android_apk/`)**:
  Requires JDK 17 and Android SDK (`compileSdk 34`, `minSdk 21`). By default, `assembleRelease` falls back to Android's debug signing config so contributors can build immediately; for release distribution, create `android_apk/keystore.properties` (`storeFile`, `storePassword`, `keyAlias`, `keyPassword`) or set `POCKETPAD_KEYSTORE*` environment variables, then run:
  ```powershell
  cd android_apk
  gradle testReleaseUnitTest assembleRelease
  ```

---

## Protocol Overview

See [PROTOCOL.md](PROTOCOL.md) for the full byte-level specification (`<2sIBHhhhhBBB`, WebSocket `/ws` messages, and REST endpoints).
