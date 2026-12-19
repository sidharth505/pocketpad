"""Integration tests for PocketPadServer (UDP discovery, UDP input, watchdog, REST, WS)."""

import asyncio
import json
import socket

import aiohttp
import pytest
import pytest_asyncio

from pocketpad.backends.base import InputBackend
from pocketpad.backends.kbm_backend import KbmBackend
from pocketpad.protocol import (
    BUTTON_MASKS,
    DISCOVERY_REQUEST,
    FLAG_RESET_ALL,
    ControllerState,
    pack_packet,
)
from pocketpad.server import PocketPadServer


class FakeXboxBackend(InputBackend):
    def __init__(self) -> None:
        self.available = True
        self.on_rumble = None
        self.states: list[ControllerState] = []
        self.reset_count = 0
        self.closed = False

    def apply_state(self, state: ControllerState) -> None:
        self.states.append(state)

    def reset(self) -> None:
        self.reset_count += 1

    def close(self) -> None:
        self.closed = True


@pytest_asyncio.fixture
async def host_server(tmp_path):
    fake_xbox = FakeXboxBackend()
    kbm = KbmBackend(send_inputs_fn=lambda inputs: len(inputs), map_vk_fn=lambda vk: 0x10)
    srv = PocketPadServer(
        host="127.0.0.1",
        discovery_port=0,
        udp_port=0,
        ws_port=0,
        lan_ip="127.0.0.1",
        token="TEST99",
        profiles_dir=tmp_path / "profiles",
        web_dir=tmp_path / "web",
        xbox_backend=fake_xbox,  # type: ignore[arg-type]
        kbm_backend=kbm,
        watchdog_timeout=0.15,
    )
    await srv.start()
    try:
        yield srv, fake_xbox
    finally:
        await srv.stop()


@pytest.mark.asyncio
async def test_udp_discovery_response(host_server) -> None:
    srv, _ = host_server
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.settimeout(2.0)
    try:
        sock.sendto(DISCOVERY_REQUEST, ("127.0.0.1", srv.discovery_port))
        data, _ = await asyncio.get_running_loop().run_in_executor(None, sock.recvfrom, 2048)
    finally:
        sock.close()

    info = json.loads(data.decode("utf-8"))
    assert info["app"] == "PocketPad"
    assert info["ip"] == "127.0.0.1"
    assert info["udpPort"] == srv.udp_port
    assert info["wsPort"] == srv.ws_port
    assert "token" not in info
    assert info["requiresToken"] is True
    assert info["version"] == 1


@pytest.mark.asyncio
async def test_http_rest_status_qr_and_profiles(host_server, tmp_path) -> None:
    srv, _ = host_server
    base = f"http://127.0.0.1:{srv.ws_port}"

    async with aiohttp.ClientSession() as session:
        async with session.get(f"{base}/api/status") as resp:
            assert resp.status == 200
            status = await resp.json()
            assert status["token"] == "TEST99"
            assert status["udp_port"] == srv.udp_port
            assert status["ws_port"] == srv.ws_port
            assert status["vigembus_available"] is True
            assert status["active_profile"] == "xbox_default"

        async with session.get(f"{base}/api/qr.svg") as resp:
            assert resp.status == 200
            assert "image/svg+xml" in resp.headers["Content-Type"]
            svg = await resp.text()
            assert "<svg" in svg

        async with session.get(f"{base}/api/profiles") as resp:
            assert resp.status == 200
            data = await resp.json()
            names = {p["name"] for p in data["profiles"]}
            assert {"xbox_default", "kbm_fps", "kbm_platformer"} <= names

        async with session.post(f"{base}/api/profiles/select", json={"name": "kbm_fps"}) as resp:
            assert resp.status == 200
            sel = await resp.json()
            assert sel["ok"] is True
            assert sel["active_profile"] == "kbm_fps"

        custom = {
            "name": "custom_test",
            "display_name": "Custom Test",
            "mode": "kbm",
            "deadzone": 0.2,
            "mouse_sensitivity": 22.0,
            "buttons": {"A": {"type": "key", "key": "SPACE"}},
        }
        async with session.post(f"{base}/api/profiles/save", json=custom) as resp:
            assert resp.status == 200
            saved = await resp.json()
            assert saved["ok"] is True
            assert saved["profile"]["name"] == "custom_test"
            assert (tmp_path / "profiles" / "custom_test.json").is_file()


@pytest.mark.asyncio
async def test_ws_auth_ping_rumble_and_udp_watchdog(host_server) -> None:
    srv, fake_xbox = host_server
    ws_url = f"ws://127.0.0.1:{srv.ws_port}/ws"

    async with aiohttp.ClientSession() as session:
        # Invalid phone token rejected
        async with session.ws_connect(f"{ws_url}?role=phone&token=WRONG") as bad_ws:
            msg = await bad_ws.receive_json()
            assert msg["type"] == "auth_error"

        # Valid phone + dashboard clients
        async with session.ws_connect(f"{ws_url}?role=phone&token=TEST99&name=Pixel") as phone_ws, \
                   session.ws_connect(f"{ws_url}?role=dashboard") as dash_ws:

            phone_auth = await phone_ws.receive_json()
            assert phone_auth["type"] == "auth_ok"
            assert phone_auth["role"] == "phone"

            dash_auth = await dash_ws.receive_json()
            assert dash_auth["type"] == "auth_ok"
            # Initial state & status messages for dashboard
            _ = await dash_ws.receive_json()
            _ = await dash_ws.receive_json()

            # Ping/Pong RTT
            await phone_ws.send_json({"type": "ping", "ts": 123456})
            pong = await phone_ws.receive_json()
            assert pong["type"] == "pong"
            assert pong["ts"] == 123456

            # Rumble callback reaches phone client
            assert srv.xbox_backend.on_rumble is not None
            srv.xbox_backend.on_rumble(0, 210, 95)
            rumble = await phone_ws.receive_json()
            assert rumble == {"type": "rumble", "player_id": 0, "large": 210, "small": 95}

            # Send UDP input packets (including out-of-order rejection)
            udp_sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            try:
                pkt2 = pack_packet(seq=2, buttons=BUTTON_MASKS["A"], lx=10000)
                pkt1 = pack_packet(seq=1, buttons=BUTTON_MASKS["B"], lx=-10000)
                udp_sock.sendto(pkt2, ("127.0.0.1", srv.udp_port))
                await asyncio.sleep(0.03)
                udp_sock.sendto(pkt1, ("127.0.0.1", srv.udp_port))  # Older seq must be dropped
                await asyncio.sleep(0.03)

                assert len(fake_xbox.states) == 1
                assert fake_xbox.states[0].seq == 2
                assert fake_xbox.states[0].buttons == BUTTON_MASKS["A"]

                # Dashboard receives state broadcast
                got_state = False
                for _ in range(5):
                    m = await asyncio.wait_for(dash_ws.receive_json(), timeout=1.0)
                    if m.get("type") == "state" and m.get("seq") == 2:
                        assert m["connected"] is True
                        assert m["buttons"] == BUTTON_MASKS["A"]
                        got_state = True
                        break
                assert got_state

                # Wait for 150ms watchdog timeout to fire
                resets_before = fake_xbox.reset_count
                await asyncio.sleep(0.25)
                assert fake_xbox.reset_count > resets_before

                # Flag reset_all triggers immediate reset on next packet
                pkt3 = pack_packet(seq=3, buttons=BUTTON_MASKS["X"], flags=FLAG_RESET_ALL)
                resets_before = fake_xbox.reset_count
                udp_sock.sendto(pkt3, ("127.0.0.1", srv.udp_port))
                await asyncio.sleep(0.05)
                assert fake_xbox.reset_count > resets_before
            finally:
                udp_sock.close()


@pytest.mark.asyncio
async def test_ws_profile_switch_and_web_static_serving(tmp_path) -> None:
    from pathlib import Path
    from pocketpad.backends.xbox_backend import XboxBackend

    real_web = Path(__file__).resolve().parent.parent / "web"
    fake_xbox = FakeXboxBackend()
    kbm = KbmBackend(send_inputs_fn=lambda inputs: len(inputs), map_vk_fn=lambda vk: 0x10)
    srv = PocketPadServer(
        host="127.0.0.1",
        discovery_port=0,
        udp_port=0,
        ws_port=0,
        lan_ip="127.0.0.1",
        token="WEB123",
        profiles_dir=tmp_path / "profiles",
        web_dir=real_web,
        xbox_backend=fake_xbox,  # type: ignore[arg-type]
        kbm_backend=kbm,
    )
    await srv.start()
    try:
        base = f"http://127.0.0.1:{srv.ws_port}"
        ws_url = f"ws://127.0.0.1:{srv.ws_port}/ws"
        async with aiohttp.ClientSession() as session:
            if (real_web / "index.html").is_file():
                async with session.get(f"{base}/") as resp:
                    assert resp.status == 200
                    assert "text/html" in resp.headers["Content-Type"]
                async with session.get(f"{base}/app.js") as resp:
                    assert resp.status == 200

            async with session.ws_connect(f"{ws_url}?role=phone&token=WEB123") as phone_ws, \
                       session.ws_connect(f"{ws_url}?role=dashboard") as dash_ws:
                await phone_ws.receive_json()
                await dash_ws.receive_json()
                await dash_ws.receive_json()
                await dash_ws.receive_json()

                await phone_ws.send_json({"type": "set_profile", "profile": "kbm_platformer"})
                p_msg = await phone_ws.receive_json()
                assert p_msg["type"] == "profile_changed"
                assert p_msg["active_profile"] == "kbm_platformer"

                d_msg = await dash_ws.receive_json()
                assert d_msg["type"] == "profile_changed"
                assert d_msg["active_profile"] == "kbm_platformer"

        # Real XboxBackend instantiation never crashes even if ViGEmBus is absent
        real_xbox = XboxBackend()
        real_xbox.apply_state(ControllerState(seq=1, buttons=BUTTON_MASKS["A"]))
        real_xbox.reset()
        real_xbox.close()
    finally:
        await srv.stop()


def test_lan_ip_priority_avoids_virtual_and_apipa() -> None:
    from pocketpad.server import _ip_priority

    candidates = [
        "127.0.0.1",
        "169.254.12.34",
        "192.168.56.1",
        "100.64.10.5",
        "172.24.0.1",
        "192.168.1.42",
    ]
    candidates.sort(key=_ip_priority)
    assert candidates[0] == "192.168.1.42"
    assert candidates[-1] in {"127.0.0.1", "169.254.12.34"}


def test_xbox_backend_skips_redundant_updates_and_forwards_rumble_zero() -> None:
    from pocketpad.backends.xbox_backend import XboxBackend

    class StubGamepad:
        def __init__(self) -> None:
            self.updates = 0
            self.resets = 0
            self.pressed: list[int] = []
            self.released: list[int] = []

        def press_button(self, button: int) -> None:
            self.pressed.append(button)

        def release_button(self, button: int) -> None:
            self.released.append(button)

        def left_joystick(self, x_value: int, y_value: int) -> None:
            pass

        def right_joystick(self, x_value: int, y_value: int) -> None:
            pass

        def left_trigger(self, value: int) -> None:
            pass

        def right_trigger(self, value: int) -> None:
            pass

        def update(self) -> None:
            self.updates += 1

        def reset(self) -> None:
            self.resets += 1

        def register_notification(self, callback_function=None) -> None:
            pass

        def unregister_notification(self) -> None:
            pass

    rumbles: list[tuple[int, int, int]] = []
    backend = XboxBackend.__new__(XboxBackend)
    backend.player_id = 0
    backend.on_rumble = lambda pid, lg, sm: rumbles.append((pid, lg, sm))
    backend.available = True
    backend.error = None
    backend._vg = None
    stub = StubGamepad()
    backend._gamepad = stub
    backend._button_map = {BUTTON_MASKS["A"]: 0x1000}
    backend._last_applied = None
    backend._last_buttons = None

    st = ControllerState(seq=1, buttons=BUTTON_MASKS["A"], lx=500)
    backend.apply_state(st)
    # Identical state (keepalive) must skip redundant gamepad.update() ioctl
    backend.apply_state(ControllerState(seq=2, buttons=BUTTON_MASKS["A"], lx=500))
    backend.apply_state(ControllerState(seq=3, buttons=BUTTON_MASKS["A"], lx=500))
    assert stub.updates == 1

    # Rumble including (0, 0) stop must be forwarded
    backend._handle_rumble(None, None, 180, 90, 0, None)
    backend._handle_rumble(None, None, 0, 0, 0, None)
    assert rumbles == [(0, 180, 90), (0, 0, 0)]

    # Reset once, second redundant reset is skipped
    backend.reset()
    backend.reset()
    assert stub.resets == 1
    assert stub.updates == 2


@pytest.mark.asyncio
async def test_analog_burst_throttled_while_discrete_flushes_immediately(host_server) -> None:
    srv, fake_xbox = host_server
    ws_url = f"ws://127.0.0.1:{srv.ws_port}/ws"

    async with aiohttp.ClientSession() as session:
        async with session.ws_connect(f"{ws_url}?role=phone&token=TEST99") as phone_ws, \
                   session.ws_connect(f"{ws_url}?role=dashboard") as dash_ws:
            await phone_ws.receive_json()  # auth_ok
            await dash_ws.receive_json()  # auth_ok
            await dash_ws.receive_json()  # initial state
            await dash_ws.receive_json()  # initial status

            udp_sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            try:
                # Rapid 20-packet analog burst (should apply all 20 to backend, throttle WS)
                for i in range(1, 21):
                    udp_sock.sendto(pack_packet(seq=i, lx=i * 500), ("127.0.0.1", srv.udp_port))
                    await asyncio.sleep(0.001)

                await asyncio.sleep(0.05)
                assert len(fake_xbox.states) == 20

                # Drain WS messages received so far
                ws_states = []
                while True:
                    try:
                        m = await asyncio.wait_for(dash_ws.receive_json(), timeout=0.02)
                        if m.get("type") == "state":
                            ws_states.append(m)
                    except asyncio.TimeoutError:
                        break
                assert 1 <= len(ws_states) < 20

                # Discrete button press must flush promptly
                udp_sock.sendto(
                    pack_packet(seq=21, buttons=BUTTON_MASKS["B"], lx=10000),
                    ("127.0.0.1", srv.udp_port),
                )
                found_b = False
                for _ in range(5):
                    m = await asyncio.wait_for(dash_ws.receive_json(), timeout=0.2)
                    if m.get("type") == "state" and m.get("buttons") == BUTTON_MASKS["B"]:
                        found_b = True
                        break
                assert found_b
            finally:
                udp_sock.close()


@pytest.mark.asyncio
async def test_security_udp_requires_ws_auth_and_blocks_cross_origin_and_bruteforce(host_server) -> None:
    from pocketpad.server import _is_loopback_ip

    srv, fake_xbox = host_server
    base = f"http://127.0.0.1:{srv.ws_port}"
    ws_url = f"ws://127.0.0.1:{srv.ws_port}/ws"

    assert _is_loopback_ip("127.0.0.1") is True
    assert _is_loopback_ip("::1") is True
    assert _is_loopback_ip("::ffff:127.0.0.1") is True
    assert _is_loopback_ip("192.168.1.50") is False

    # 1. UDP input from unauthenticated IP must be dropped
    udp_sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        udp_sock.sendto(pack_packet(seq=1, buttons=BUTTON_MASKS["A"]), ("127.0.0.1", srv.udp_port))
        await asyncio.sleep(0.03)
        assert len(fake_xbox.states) == 0
    finally:
        udp_sock.close()

    async with aiohttp.ClientSession() as session:
        # 2. Cross-origin HTTP request must be rejected (403)
        async with session.get(f"{base}/api/status", headers={"Origin": "https://evil.example"}) as resp:
            assert resp.status == 403

        # 3. Unauthenticated WS client sending non-auth message must be rejected
        async with session.ws_connect(ws_url) as anon_ws:
            await anon_ws.send_json({"type": "set_profile", "profile": "kbm_fps"})
            err = await anon_ws.receive_json()
            assert err["type"] == "auth_error"
            assert err["error"] == "unauthorized"

        # 4. Rate limit after 5 bad token attempts
        for _ in range(5):
            async with session.ws_connect(f"{ws_url}?role=phone&token=BAD") as bad_ws:
                m = await bad_ws.receive_json()
                assert m["error"] == "invalid_token"
        async with session.ws_connect(f"{ws_url}?role=phone&token=TEST99") as locked_ws:
            m = await locked_ws.receive_json()
            assert m["error"] == "too_many_attempts"


def test_profile_save_clamps_bounds_and_rejects_invalid_keys(tmp_path) -> None:
    from pocketpad.profiles import ProfileManager

    pm = ProfileManager(tmp_path / "profiles")
    saved = pm.save_profile(
        {
            "name": "bounded",
            "display_name": "  Bounded Profile  ",
            "mode": "kbm",
            "deadzone": 99.0,
            "mouse_sensitivity": 999.0,
            "mouse_curve": 0.01,
            "buttons": {"A": {"type": "key", "key": "space"}},
        }
    )
    assert saved["deadzone"] == 0.45
    assert saved["mouse_sensitivity"] == 100.0
    assert saved["mouse_curve"] == 0.5
    assert saved["buttons"]["A"]["key"] == "SPACE"

    with pytest.raises(ValueError):
        pm.save_profile(
            {
                "name": "bad_key",
                "mode": "kbm",
                "buttons": {"A": {"type": "key", "key": "NOT_A_REAL_KEY"}},
            }
        )


