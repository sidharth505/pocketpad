# PocketPad Mobile App (Android / Flutter)

Low-latency Android controller APK for **PocketPad**, streaming 20-byte binary UDP packets (`<2sIBHhhhhBBB`) at up to 120 Hz over Wi-Fi LAN or USB tethering, with QR/LAN discovery, WebSocket pairing, RTT telemetry, profile switching, and Xbox rumble haptics.

## Architecture

- [`lib/net/protocol.dart`](lib/net/protocol.dart): 20-byte Little-Endian packet encoder/decoder, button bitmasks (`A`..`Guide`), flags (`reset_all`, `keepalive`), `pocketpad://` QR URI parser, and discovery payload parser.
- [`lib/net/controller_client.dart`](lib/net/controller_client.dart): UDP discovery (`POCKETPAD_DISCOVER` on `:55550`), coalesced 60–120 Hz UDP input sender + 20 Hz keepalive (`:55551`), WebSocket client (`:55552/ws`), `SharedPreferences` recent hosts & controller settings, and Android vibration/haptics bridge.
- [`lib/ui/connect_screen.dart`](lib/ui/connect_screen.dart): Auto-discovered LAN hosts list, `mobile_scanner` QR scanner, manual IP/port/token entry (for USB tethering), and recent hosts list.
- [`lib/ui/widgets/`](lib/ui/widgets/): Raw `Listener` (`PointerEvent.pointer`) multi-touch controls (`analog_stick.dart`, `dpad_widget.dart`, `abxy_cluster.dart`, `trigger_bumper.dart`) with radial clamping, configurable deadzone, 8-way D-pad, and analog vertical drag on `LT`/`RT`.
- [`lib/ui/gamepad_screen.dart`](lib/ui/gamepad_screen.dart): Forced landscape, `immersiveSticky` fullscreen, `WakelockPlus`, ergonomic Xbox layout, and top-center HUD pill (ping ms, Xbox/KBM profile switcher, settings drawer, disconnect).
- [`test/protocol_test.dart`](test/protocol_test.dart): Unit tests for 20-byte binary layout, bitmasks, normalization, and URI/discovery parsing.

## Build & Test Requirements

On this machine:
- **Installed**: JDK 17 (`C:\Program Files\Eclipse Adoptium\jdk-17.0.21.10002-hotspot`), Android SDK (`C:\Android\Sdk`, `platforms/android-34`, `build-tools/34.0.0`, `adb`), Gradle 8.10.2 cache.
- **Missing**: Flutter SDK (`flutter` / `dart` CLI).

Once Flutter SDK is installed and on `PATH` (with `JAVA_HOME` and `ANDROID_HOME=C:\Android\Sdk` set):

```powershell
cd mobile_app
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```

Output APK will be generated at `mobile_app/build/app/outputs/flutter-apk/app-release.apk`.
