# PocketPad Network & Input Protocol (v1)

PocketPad streams low-latency gamepad state from an Android phone to a Windows PC host over a local network (Wi-Fi LAN or USB tethering) using UDP for discovery and real-time input, and HTTP + WebSockets for pairing, dashboard telemetry, profile switching, and rumble haptics.

---

## 1. Ports Overview

| Service | Transport | Port | Purpose |
| :--- | :--- | :--- | :--- |
| Host Discovery | UDP | `55550` | Broadcast/unicast LAN discovery |
| Input Stream | UDP | `55551` | 20-byte binary controller packets (60–120 Hz + 20 Hz keepalive) |
| HTTP & WebSocket | TCP | `55552` | REST API, Web Dashboard (`/`), and WebSocket (`/ws`) |

Pairing URI format (encoded in QR code):
```text
pocketpad://<ip>:<udpPort>:<wsPort>:<token>
```
Example:
```text
pocketpad://192.168.1.42:55551:55552:A7F9C2
```

---

## 2. UDP Discovery (Port `55550`)

- **Request**: Client broadcasts (e.g. `255.255.255.255:55550` or subnet broadcast) or unicasts the exact UTF-8 payload:
  ```text
  POCKETPAD_DISCOVER
  ```
- **Response**: Host replies via UDP unicast to the sender's `(ip, port)` with a UTF-8 JSON object (note: the pairing `token` is **never** sent in discovery responses so it cannot be sniffed or queried by other devices on the LAN):
  ```json
  {
    "app": "PocketPad",
    "name": "DESKTOP-PC",
    "ip": "192.168.1.42",
    "udpPort": 55551,
    "wsPort": 55552,
    "requiresToken": true,
    "version": 1
  }
  ```

---

## 3. Binary UDP Input Packet (Port `55551`)

Every controller state packet is **exactly 20 bytes**, **Little-Endian**, matching Python `struct` format `"<2sIBHhhhhBBB"`.

| Offset | Size | Type | Field | Description |
| :--- | :--- | :--- | :--- | :--- |
| `0` | 2 | `char[2]` | `magic` | ASCII `"PP"` (`0x50, 0x50`) |
| `2` | 4 | `uint32` | `seq` | Monotonic sequence number (wraps around `2^32`) |
| `6` | 1 | `uint8` | `player_id` | Player slot `0..3` (default `0`) |
| `7` | 2 | `uint16` | `buttons` | Button bitmask (see table below) |
| `9` | 2 | `int16` | `lx` | Left stick X (`-32768` left .. `32767` right) |
| `11` | 2 | `int16` | `ly` | Left stick Y (`-32768` down .. `32767` up) |
| `13` | 2 | `int16` | `rx` | Right stick X (`-32768` left .. `32767` right) |
| `15` | 2 | `int16` | `ry` | Right stick Y (`-32768` down .. `32767` up) |
| `17` | 1 | `uint8` | `lt` | Left trigger (`0..255`) |
| `18` | 1 | `uint8` | `rt` | Right trigger (`0..255`) |
| `19` | 1 | `uint8` | `flags` | Bit flags (see table below) |

### Button Bitmask (`buttons`, `uint16`)

| Bit | Mask | Button |
| :--- | :--- | :--- |
| `0` | `0x0001` | `A` |
| `1` | `0x0002` | `B` |
| `2` | `0x0004` | `X` |
| `3` | `0x0008` | `Y` |
| `4` | `0x0010` | `LB` |
| `5` | `0x0020` | `RB` |
| `6` | `0x0040` | `Back` |
| `7` | `0x0080` | `Start` |
| `8` | `0x0100` | `L3` |
| `9` | `0x0200` | `R3` |
| `10` | `0x0400` | `DUp` |
| `11` | `0x0800` | `DDown` |
| `12` | `0x1000` | `DLeft` |
| `13` | `0x2000` | `DRight` |
| `14` | `0x4000` | `Guide` |
| `15` | `0x8000` | Reserved (`0`) |

### Flags Bitmask (`flags`, `uint8`)

| Bit | Mask | Name | Description |
| :--- | :--- | :--- | :--- |
| `0` | `0x01` | `reset_all` | Immediately release all buttons, axes, and triggers |
| `1` | `0x02` | `keepalive` | Periodic keepalive packet (no new input change required) |

### Security & Access Rules

- **Authenticated UDP Stream**: The host drops UDP `:55551` input packets from any IP address that does not currently have an active, token-authenticated `phone` WebSocket session on `/ws`. Disconnecting the phone WebSocket immediately revokes UDP access and resets inputs.
- **Localhost-Only Dashboard & HTTP API**: `/`, `/api/*`, and `role=dashboard` WebSocket connections are restricted to loopback (`127.0.0.1` / `::1`) with cross-origin browser requests rejected.
- **Monotonic Check (uint32 wraparound)**: A packet with `seq` is accepted if `seq != last_seq` and `((seq - last_seq) & 0xFFFFFFFF) < 0x80000000` (signed 32-bit modular difference > 0). Out-of-order or duplicate packets are silently dropped.
- **Safety Watchdog**: If no valid UDP packet (input or keepalive) is received for **500 ms**, the host resets all controller/keyboard/mouse inputs to neutral.

---

## 4. WebSocket Endpoint (`/ws` on Port `55552`)

URL: `ws://<ip>:55552/ws`

### Connection & Authentication

- **Phone client** connects with `?role=phone&token=<token>` (or sends an `auth` message immediately after connecting):
  ```json
  { "type": "auth", "role": "phone", "token": "A7F9C2", "name": "Pixel 7" }
  ```
- **Dashboard client** connects with `?role=dashboard` (or sends `{ "type": "auth", "role": "dashboard" }`).
- **Server Auth Response**:
  - Success:
    ```json
    {
      "type": "auth_ok",
      "role": "phone",
      "active_profile": "xbox_default",
      "profiles": ["xbox_default", "kbm_fps", "kbm_platformer"],
      "vigembus_available": true
    }
    ```
  - Failure (bad token for phone):
    ```json
    { "type": "auth_error", "error": "invalid_token" }
    ```
    Server closes the socket with code `4001`.

### Client -> Server Messages

- **Ping (RTT measurement)**:
  ```json
  { "type": "ping", "ts": 1734500000123 }
  ```
- **Report RTT (optional from phone so dashboard displays phone RTT)**:
  ```json
  { "type": "rtt", "rtt_ms": 4.5 }
  ```
- **Switch Active Profile**:
  ```json
  { "type": "set_profile", "profile": "kbm_fps" }
  ```

### Server -> Client Messages

- **Pong**:
  ```json
  { "type": "pong", "ts": 1734500000123, "server_ts": 1734500000125 }
  ```
- **Profile Changed** (broadcast to all connected WS clients):
  ```json
  {
    "type": "profile_changed",
    "active_profile": "kbm_fps",
    "profile": { "...": "full profile JSON" }
  }
  ```
- **Live Controller State** (broadcast to dashboard clients for visualizer):
  ```json
  {
    "type": "state",
    "player_id": 0,
    "seq": 42,
    "buttons": 1,
    "lx": 0,
    "ly": 32767,
    "rx": -1200,
    "ry": 400,
    "lt": 0,
    "rt": 255,
    "flags": 0,
    "connected": true,
    "rtt_ms": 4.5,
    "active_profile": "xbox_default"
  }
  ```
- **Connection Status Update** (broadcast to dashboard clients):
  ```json
  {
    "type": "status",
    "connected_clients": 1,
    "phone_connected": true,
    "phone_name": "Pixel 7",
    "rtt_ms": 4.5,
    "vigembus_available": true,
    "active_profile": "xbox_default"
  }
  ```
- **Rumble Event** (sent to phone clients when ViGEmBus triggers Xbox vibration):
  ```json
  { "type": "rumble", "player_id": 0, "large": 180, "small": 90 }
  ```

---

## 5. HTTP REST API (Port `55552`)

- **Static Web Dashboard**: `GET /` serves `pc_host/web/index.html` and static assets (`/styles.css`, `/app.js`).

### `GET /api/status`
Returns host connection info, pairing token, driver availability, and client status:
```json
{
  "app": "PocketPad",
  "version": 1,
  "lan_ip": "192.168.1.42",
  "udp_port": 55551,
  "ws_port": 55552,
  "discovery_port": 55550,
  "token": "A7F9C2",
  "vigembus_available": true,
  "active_profile": "xbox_default",
  "connected_clients": 1,
  "phone_connected": true,
  "phone_name": "Pixel 7",
  "rtt_ms": 4.5
}
```

### `GET /api/qr.svg`
Returns `Content-Type: image/svg+xml` containing the QR code for:
`pocketpad://<lan_ip>:<udp_port>:<ws_port>:<token>`

### `GET /api/profiles`
Returns active profile name and list of all profile objects:
```json
{
  "active_profile": "xbox_default",
  "profiles": [
    {
      "name": "xbox_default",
      "display_name": "Xbox 360 Controller",
      "mode": "xbox",
      "deadzone": 0.08,
      "mouse_sensitivity": 15.0,
      "mouse_curve": 1.2,
      "left_stick": { "type": "xbox_left_stick" },
      "right_stick": { "type": "xbox_right_stick" },
      "triggers": {
        "lt": { "type": "xbox_lt", "threshold": 30 },
        "rt": { "type": "xbox_rt", "threshold": 30 }
      },
      "buttons": {}
    }
  ]
}
```

### `POST /api/profiles/select`
Request JSON:
```json
{ "name": "kbm_fps" }
```
(Also accepts `"profile"` as an alias for `"name"`.)

Response JSON (`200 OK`):
```json
{ "ok": true, "active_profile": "kbm_fps", "profile": { "...": "..." } }
```

### `POST /api/profiles/save`
Creates or updates a profile JSON file in `pc_host/profiles/<name>.json`.

Request JSON:
```json
{
  "name": "custom_fps",
  "display_name": "Custom FPS",
  "mode": "kbm",
  "deadzone": 0.15,
  "mouse_sensitivity": 20.0,
  "mouse_curve": 1.4,
  "left_stick": { "type": "wasd", "up": "W", "down": "S", "left": "A", "right": "D" },
  "right_stick": { "type": "mouse" },
  "triggers": {
    "lt": { "type": "mouse", "button": "right", "threshold": 40 },
    "rt": { "type": "mouse", "button": "left", "threshold": 40 }
  },
  "buttons": {
    "A": { "type": "key", "key": "SPACE" }
  }
}
```
Response JSON (`200 OK`):
```json
{ "ok": true, "profile": { "...": "..." } }
```
