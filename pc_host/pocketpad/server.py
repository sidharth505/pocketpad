"""Asyncio UDP + HTTP + WebSocket host server for PocketPad."""

from __future__ import annotations

import asyncio
from dataclasses import dataclass
import io
import ipaddress
import json
import logging
import os
from pathlib import Path
import secrets
import socket
import sys
import time
from typing import Any
from urllib.parse import urlparse

from aiohttp import WSMsgType, web
import qrcode
import qrcode.image.svg

from .backends.kbm_backend import KbmBackend
from .backends.xbox_backend import XboxBackend
from .profiles import ProfileManager
from .protocol import (
    DISCOVERY_PORT,
    DISCOVERY_REQUEST,
    HTTP_WS_PORT,
    INPUT_PORT,
    PROTOCOL_VERSION,
    ControllerState,
    is_newer_seq,
    unpack_packet,
)

logger = logging.getLogger(__name__)

_STATE_BROADCAST_INTERVAL = 1.0 / 35.0  # ~35 Hz cap for analog visualizer updates


def _ip_priority(ip_str: str) -> tuple[int, str]:
    """Score candidate IPv4 addresses so real LAN/USB-tethering IPs beat virtual adapters."""
    try:
        ip = ipaddress.IPv4Address(ip_str)
    except ValueError:
        return (99, ip_str)

    if ip.is_loopback or ip.is_link_local or ip.is_multicast or ip.is_unspecified:
        return (90, ip_str)
    # VirtualBox Host-Only default (192.168.56.x)
    if ip in ipaddress.IPv4Network("192.168.56.0/24"):
        return (50, ip_str)
    # Tailscale / CGNAT (100.64.0.0/10)
    if ip in ipaddress.IPv4Network("100.64.0.0/10"):
        return (40, ip_str)
    # Common WSL / Docker / Hyper-V bridge range (172.16.0.0/12)
    if ip in ipaddress.IPv4Network("172.16.0.0/12"):
        return (20, ip_str)
    # Typical home/office LAN or Android USB tethering (192.168.x.x / 10.x.x.x)
    if ip in ipaddress.IPv4Network("192.168.0.0/16"):
        return (0, ip_str)
    if ip in ipaddress.IPv4Network("10.0.0.0/8"):
        return (5, ip_str)
    return (30, ip_str)


def _route_ip_for_target(target_ip: str, target_port: int = 80) -> str | None:
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        sock.connect((target_ip, target_port))
        candidate = sock.getsockname()[0]
        if candidate and not candidate.startswith("127.") and not candidate.startswith("169.254."):
            return candidate
    except OSError:
        return None
    finally:
        sock.close()
    return None


def get_lan_ip() -> str:
    """Detect the host's most likely reachable LAN IPv4 address, avoiding virtual/APIPA adapters."""
    candidates: list[str] = []

    routed = _route_ip_for_target("8.8.8.8", 80)
    if routed:
        candidates.append(routed)

    try:
        hostname = socket.gethostname()
        for info in socket.getaddrinfo(hostname, None, socket.AF_INET):
            ip_str = info[4][0]
            if ip_str and ip_str not in candidates:
                candidates.append(ip_str)
    except OSError:
        pass

    valid = [
        ip for ip in candidates
        if not ip.startswith("127.") and not ip.startswith("169.254.")
    ]
    if valid:
        # Prefer routed IP when it is already a top-tier LAN address; otherwise sort by priority.
        if routed in valid and _ip_priority(routed)[0] <= 10:
            return routed
        valid.sort(key=_ip_priority)
        return valid[0]

    return "127.0.0.1"


def generate_token() -> str:
    """Generate an 8-character uppercase pairing token (32-bit entropy)."""
    return secrets.token_hex(4).upper()


def _is_loopback_ip(ip_str: str | None) -> bool:
    if not ip_str:
        return False
    # Strip optional IPv6 zone index (e.g. ::1%lo)
    clean = ip_str.split("%", 1)[0].strip()
    try:
        addr = ipaddress.ip_address(clean)
    except ValueError:
        return False
    if isinstance(addr, ipaddress.IPv6Address) and addr.ipv4_mapped is not None:
        return addr.ipv4_mapped.is_loopback
    return addr.is_loopback


def _is_loopback_request(request: web.Request) -> bool:
    """Verify request comes from loopback and any browser Origin is localhost."""
    if not _is_loopback_ip(request.remote):
        return False
    origin = request.headers.get("Origin")
    if origin:
        try:
            host = (urlparse(origin).hostname or "").lower()
        except Exception:
            return False
        if host not in {"localhost", "127.0.0.1", "::1"}:
            return False
    return True


def generate_qr_svg(uri: str) -> str:
    """Generate an SVG QR code string for a PocketPad pairing URI."""
    qr = qrcode.QRCode(
        version=None,
        error_correction=qrcode.constants.ERROR_CORRECT_M,
        box_size=8,
        border=2,
    )
    qr.add_data(uri)
    qr.make(fit=True)
    img = qr.make_image(image_factory=qrcode.image.svg.SvgPathImage)
    buf = io.BytesIO()
    img.save(buf)
    return buf.getvalue().decode("utf-8")


@dataclass
class _WsClient:
    ws: web.WebSocketResponse
    role: str  # "phone" | "dashboard"
    name: str | None = None
    peer_ip: str = ""


class _DiscoveryProtocol(asyncio.DatagramProtocol):
    def __init__(self, server: PocketPadServer) -> None:
        self.server = server
        self.transport: asyncio.DatagramTransport | None = None

    def connection_made(self, transport: asyncio.BaseTransport) -> None:
        self.transport = transport  # type: ignore[assignment]

    def datagram_received(self, data: bytes, addr: tuple[str, int]) -> None:
        if data.strip() != DISCOVERY_REQUEST or self.transport is None:
            return
        reply_ip = self.server.resolve_ip_for_peer(addr[0])
        payload = json.dumps(self.server.discovery_payload(ip_override=reply_ip)).encode("utf-8")
        self.transport.sendto(payload, addr)


class _InputProtocol(asyncio.DatagramProtocol):
    def __init__(self, server: PocketPadServer) -> None:
        self.server = server

    def datagram_received(self, data: bytes, addr: tuple[str, int]) -> None:
        self.server.handle_udp_datagram(data, addr)


def _default_web_dir(base_dir: Path) -> Path:
    if getattr(sys, "frozen", False) and hasattr(sys, "_MEIPASS"):
        return Path(sys._MEIPASS) / "web"  # type: ignore[attr-defined]
    return base_dir / "web"


def _default_profiles_dir(base_dir: Path) -> Path:
    if getattr(sys, "frozen", False):
        appdata = os.environ.get("APPDATA")
        if appdata:
            return Path(appdata) / "PocketPad" / "profiles"
        return Path.home() / ".pocketpad" / "profiles"
    return base_dir / "profiles"


class PocketPadServer:
    """Coordinates UDP discovery, UDP input, safety watchdog, and HTTP/WS APIs."""

    def __init__(
        self,
        *,
        host: str = "0.0.0.0",
        discovery_port: int = DISCOVERY_PORT,
        udp_port: int = INPUT_PORT,
        ws_port: int = HTTP_WS_PORT,
        lan_ip: str | None = None,
        token: str | None = None,
        profiles_dir: Path | None = None,
        web_dir: Path | None = None,
        xbox_backend: XboxBackend | None = None,
        kbm_backend: KbmBackend | None = None,
        watchdog_timeout: float = 0.5,
    ) -> None:
        base_dir = Path(__file__).resolve().parent.parent
        self.host = host
        self.discovery_port = discovery_port
        self.udp_port = udp_port
        self.ws_port = ws_port
        self._explicit_lan_ip = lan_ip
        self.lan_ip = lan_ip or get_lan_ip()
        self.host_name = socket.gethostname()
        self.token = token or generate_token()
        self.watchdog_timeout = watchdog_timeout

        self.profiles = ProfileManager(profiles_dir or _default_profiles_dir(base_dir))
        self.web_dir = Path(web_dir) if web_dir is not None else _default_web_dir(base_dir)

        self.xbox_backend = xbox_backend or XboxBackend(on_rumble=self._on_rumble_threadsafe)
        if xbox_backend is not None and xbox_backend.on_rumble is None:
            xbox_backend.on_rumble = self._on_rumble_threadsafe

        self.kbm_backend = kbm_backend or KbmBackend(self.profiles.active_profile)
        self.kbm_backend.update_profile(self.profiles.active_profile)

        self.loop: asyncio.AbstractEventLoop | None = None
        self._discovery_transport: asyncio.DatagramTransport | None = None
        self._input_transport: asyncio.DatagramTransport | None = None
        self._runner: web.AppRunner | None = None
        self._site: web.TCPSite | None = None
        self._watchdog_task: asyncio.Task[None] | None = None
        self._tick_task: asyncio.Task[None] | None = None
        self._bcast_task: asyncio.Task[None] | None = None

        self._ws_clients: dict[web.WebSocketResponse, _WsClient] = {}
        self._authorized_phone_ips: set[str] = set()
        self._auth_failures: dict[str, list[float]] = {}
        self._last_seq: int | None = None
        self._last_packet_time: float = 0.0
        self._udp_connected: bool = False
        self._latest_state = ControllerState()
        self._rtt_ms: float | None = None
        self._last_state_bcast_time: float = 0.0
        self._state_dirty: bool = False
        self._discrete_dirty: bool = False
        self._status_dirty: bool = False
        self._state_event: asyncio.Event | None = None

    def resolve_ip_for_peer(self, peer_ip: str) -> str:
        """Return the host IP reachable by peer_ip (for multi-homed discovery replies)."""
        if self._explicit_lan_ip is not None:
            return self._explicit_lan_ip
        if peer_ip.startswith("127."):
            return self.lan_ip
        routed = _route_ip_for_target(peer_ip, self.discovery_port or 55550)
        return routed or self.lan_ip

    def pairing_uri(self) -> str:
        return f"pocketpad://{self.lan_ip}:{self.udp_port}:{self.ws_port}:{self.token}"

    def discovery_payload(self, *, ip_override: str | None = None) -> dict[str, Any]:
        # Never broadcast the pairing token over unauthenticated LAN discovery.
        return {
            "app": "PocketPad",
            "name": self.host_name,
            "ip": ip_override or self.lan_ip,
            "udpPort": self.udp_port,
            "wsPort": self.ws_port,
            "requiresToken": True,
            "version": PROTOCOL_VERSION,
        }

    def status_payload(self) -> dict[str, Any]:
        phone_clients = [c for c in self._ws_clients.values() if c.role == "phone"]
        phone_name = phone_clients[0].name if phone_clients else None
        phone_connected = bool(phone_clients) or self._udp_connected
        return {
            "app": "PocketPad",
            "version": PROTOCOL_VERSION,
            "lan_ip": self.lan_ip,
            "udp_port": self.udp_port,
            "ws_port": self.ws_port,
            "discovery_port": self.discovery_port,
            "token": self.token,
            "vigembus_available": self.xbox_backend.available,
            "active_profile": self.profiles.active_name,
            "connected_clients": len(phone_clients),
            "phone_connected": phone_connected,
            "phone_name": phone_name,
            "rtt_ms": self._rtt_ms,
        }

    async def start(self) -> None:
        self.loop = asyncio.get_running_loop()
        self._state_event = asyncio.Event()

        self._discovery_transport, _ = await self.loop.create_datagram_endpoint(
            lambda: _DiscoveryProtocol(self),
            local_addr=(self.host, self.discovery_port),
            allow_broadcast=True,
        )
        disc_sock = self._discovery_transport.get_extra_info("socket")
        if disc_sock is not None:
            self.discovery_port = disc_sock.getsockname()[1]

        self._input_transport, _ = await self.loop.create_datagram_endpoint(
            lambda: _InputProtocol(self),
            local_addr=(self.host, self.udp_port),
        )
        in_sock = self._input_transport.get_extra_info("socket")
        if in_sock is not None:
            self.udp_port = in_sock.getsockname()[1]
            try:
                in_sock.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 65536)
            except OSError:
                pass

        app = self._build_app()
        self._runner = web.AppRunner(app, access_log=None)
        await self._runner.setup()
        self._site = web.TCPSite(self._runner, self.host, self.ws_port)
        await self._site.start()

        if self._site._server and self._site._server.sockets:  # type: ignore[attr-defined]
            self.ws_port = self._site._server.sockets[0].getsockname()[1]  # type: ignore[attr-defined]

        self._bcast_task = asyncio.create_task(self._ws_broadcast_loop(), name="pocketpad-ws-bcast")
        self._watchdog_task = asyncio.create_task(self._watchdog_loop(), name="pocketpad-watchdog")
        self._tick_task = asyncio.create_task(self._tick_loop(), name="pocketpad-kbm-tick")

        logger.info(
            "PocketPad listening — LAN=%s UDP Discovery=:%d UDP Input=:%d HTTP/WS=:%d Token=%s",
            self.lan_ip,
            self.discovery_port,
            self.udp_port,
            self.ws_port,
            self.token,
        )

    async def stop(self) -> None:
        for task in (self._bcast_task, self._watchdog_task, self._tick_task):
            if task is not None:
                task.cancel()
                try:
                    await task
                except asyncio.CancelledError:
                    pass
        self._bcast_task = None
        self._watchdog_task = None
        self._tick_task = None

        for ws in list(self._ws_clients.keys()):
            try:
                await ws.close()
            except Exception:
                pass
        self._ws_clients.clear()

        if self._discovery_transport is not None:
            self._discovery_transport.close()
            self._discovery_transport = None
        if self._input_transport is not None:
            self._input_transport.close()
            self._input_transport = None

        if self._runner is not None:
            await self._runner.cleanup()
            self._runner = None
            self._site = None

        self._reset_all_backends()
        self.xbox_backend.close()
        self.kbm_backend.close()

    def _build_app(self) -> web.Application:
        @web.middleware
        async def _localhost_guard(
            request: web.Request,
            handler: Any,
        ) -> web.StreamResponse:
            # /ws handles its own role-based auth (phone token vs localhost dashboard).
            if request.path != "/ws" and not _is_loopback_request(request):
                return web.json_response({"ok": False, "error": "localhost_only"}, status=403)
            return await handler(request)

        app = web.Application(client_max_size=65536, middlewares=[_localhost_guard])
        app.router.add_get("/api/status", self._http_status)
        app.router.add_get("/api/qr.svg", self._http_qr_svg)
        app.router.add_get("/api/profiles", self._http_profiles)
        app.router.add_post("/api/profiles/select", self._http_select_profile)
        app.router.add_post("/api/profiles/save", self._http_save_profile)
        app.router.add_get("/ws", self._ws_handler)
        app.router.add_get("/", self._http_index)
        if self.web_dir.is_dir():
            app.router.add_static("/", self.web_dir, show_index=False)
        return app

    # ------------------------------------------------------------------
    # HTTP Handlers
    # ------------------------------------------------------------------

    async def _http_index(self, _request: web.Request) -> web.StreamResponse:
        index_path = self.web_dir / "index.html"
        if index_path.is_file():
            return web.FileResponse(index_path)
        return web.Response(text="PocketPad Host Backend Running", content_type="text/plain")

    async def _http_status(self, _request: web.Request) -> web.Response:
        return web.json_response(self.status_payload())

    async def _http_qr_svg(self, _request: web.Request) -> web.Response:
        svg = generate_qr_svg(self.pairing_uri())
        return web.Response(text=svg, content_type="image/svg+xml")

    async def _http_profiles(self, _request: web.Request) -> web.Response:
        return web.json_response(
            {
                "active_profile": self.profiles.active_name,
                "profiles": self.profiles.list_profiles(),
            }
        )

    async def _http_select_profile(self, request: web.Request) -> web.Response:
        try:
            body = await request.json()
        except Exception:
            return web.json_response({"ok": False, "error": "invalid_json"}, status=400)

        name = str(body.get("name") or body.get("profile") or "").strip()
        try:
            profile = await self.select_profile(name)
        except KeyError:
            return web.json_response({"ok": False, "error": "unknown_profile"}, status=404)

        return web.json_response(
            {"ok": True, "active_profile": self.profiles.active_name, "profile": profile}
        )

    async def _http_save_profile(self, request: web.Request) -> web.Response:
        try:
            body = await request.json()
        except Exception:
            return web.json_response({"ok": False, "error": "invalid_json"}, status=400)

        try:
            saved = self.profiles.save_profile(body)
        except ValueError as exc:
            return web.json_response({"ok": False, "error": str(exc)}, status=400)

        if saved["name"] == self.profiles.active_name:
            self.kbm_backend.update_profile(saved)
            await self._broadcast_all(
                {
                    "type": "profile_changed",
                    "active_profile": self.profiles.active_name,
                    "profile": saved,
                }
            )

        return web.json_response({"ok": True, "profile": saved})

    # ------------------------------------------------------------------
    # WebSocket Handler
    # ------------------------------------------------------------------

    @staticmethod
    def _enable_tcp_nodelay(request: web.Request) -> None:
        transport = request.transport
        if transport is None:
            return
        sock = transport.get_extra_info("socket")
        if sock is not None:
            try:
                sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            except OSError:
                pass

    def _is_rate_limited(self, peer_ip: str) -> bool:
        now = time.monotonic()
        recent = [ts for ts in self._auth_failures.get(peer_ip, []) if (now - ts) < 60.0]
        if recent:
            self._auth_failures[peer_ip] = recent
        else:
            self._auth_failures.pop(peer_ip, None)
        return len(recent) >= 5

    def _record_auth_failure(self, peer_ip: str) -> None:
        now = time.monotonic()
        recent = [ts for ts in self._auth_failures.get(peer_ip, []) if (now - ts) < 60.0]
        recent.append(now)
        self._auth_failures[peer_ip] = recent

    def _refresh_authorized_phone_ips(self) -> None:
        self._authorized_phone_ips = {
            c.peer_ip for c in self._ws_clients.values() if c.role == "phone" and c.peer_ip
        }

    async def _ws_handler(self, request: web.Request) -> web.WebSocketResponse:
        self._enable_tcp_nodelay(request)
        ws = web.WebSocketResponse(heartbeat=30.0, max_msg_size=65536)
        await ws.prepare(request)

        peer_ip = str(request.remote or "")
        role = request.query.get("role", "").strip().lower()
        token = request.query.get("token", "").strip()
        name = request.query.get("name")

        client: _WsClient | None = None
        if role == "dashboard":
            if not _is_loopback_request(request):
                await ws.send_json({"type": "auth_error", "error": "localhost_only"})
                await ws.close(code=4003, message=b"localhost_only")
                return ws
            client = _WsClient(ws=ws, role="dashboard", name=name, peer_ip=peer_ip)
        elif role == "phone":
            if self._is_rate_limited(peer_ip):
                await ws.send_json({"type": "auth_error", "error": "too_many_attempts"})
                await ws.close(code=4029, message=b"too_many_attempts")
                return ws
            if not token or not secrets.compare_digest(token, self.token):
                self._record_auth_failure(peer_ip)
                await ws.send_json({"type": "auth_error", "error": "invalid_token"})
                await ws.close(code=4001, message=b"invalid_token")
                return ws
            self._auth_failures.pop(peer_ip, None)
            client = _WsClient(ws=ws, role="phone", name=name or "Phone", peer_ip=peer_ip)

        if client is not None:
            await self._register_ws_client(client)

        try:
            async for msg in ws:
                if msg.type != WSMsgType.TEXT:
                    continue
                try:
                    data = json.loads(msg.data)
                except json.JSONDecodeError:
                    continue
                if not isinstance(data, dict):
                    continue

                msg_type = data.get("type")
                if msg_type == "auth":
                    auth_role = str(data.get("role", "")).strip().lower()
                    auth_token = str(data.get("token", "")).strip()
                    auth_name = data.get("name")
                    if auth_role == "dashboard":
                        if not _is_loopback_request(request):
                            await ws.send_json({"type": "auth_error", "error": "localhost_only"})
                            await ws.close(code=4003, message=b"localhost_only")
                            break
                        client = _WsClient(
                            ws=ws,
                            role="dashboard",
                            name=str(auth_name)[:64] if auth_name else None,
                            peer_ip=peer_ip,
                        )
                        await self._register_ws_client(client)
                    elif auth_role == "phone":
                        if self._is_rate_limited(peer_ip):
                            await ws.send_json({"type": "auth_error", "error": "too_many_attempts"})
                            await ws.close(code=4029, message=b"too_many_attempts")
                            break
                        if not auth_token or not secrets.compare_digest(auth_token, self.token):
                            self._record_auth_failure(peer_ip)
                            await ws.send_json({"type": "auth_error", "error": "invalid_token"})
                            await ws.close(code=4001, message=b"invalid_token")
                            break
                        self._auth_failures.pop(peer_ip, None)
                        client = _WsClient(
                            ws=ws,
                            role="phone",
                            name=str(auth_name)[:64] if auth_name else "Phone",
                            peer_ip=peer_ip,
                        )
                        await self._register_ws_client(client)
                    else:
                        await ws.send_json({"type": "auth_error", "error": "invalid_role"})
                        await ws.close(code=4001, message=b"invalid_role")
                        break
                    continue
                elif client is None:
                    await ws.send_json({"type": "auth_error", "error": "unauthorized"})
                    await ws.close(code=4001, message=b"unauthorized")
                    break

                if msg_type == "ping":
                    await ws.send_json(
                        {
                            "type": "pong",
                            "ts": data.get("ts"),
                            "server_ts": int(time.time() * 1000),
                        }
                    )
                elif msg_type == "rtt":
                    rtt_val = data.get("rtt_ms")
                    if isinstance(rtt_val, (int, float)):
                        self._rtt_ms = float(rtt_val)
                        await self._broadcast_status()
                elif msg_type == "set_profile":
                    prof_name = str(data.get("profile") or data.get("name") or "").strip()
                    if prof_name:
                        try:
                            await self.select_profile(prof_name)
                        except KeyError:
                            await ws.send_json({"type": "error", "error": "unknown_profile"})
        finally:
            removed = self._ws_clients.pop(ws, None)
            if removed is not None and removed.role == "phone":
                self._refresh_authorized_phone_ips()
                if not self._authorized_phone_ips and self._udp_connected:
                    self._reset_all_backends()
                    self._udp_connected = False
                    self._last_seq = None
                    self._latest_state = ControllerState()
                    await self._broadcast_state()
                await self._broadcast_status()

        return ws

    async def _register_ws_client(self, client: _WsClient) -> None:
        self._ws_clients[client.ws] = client
        if client.role == "phone":
            self._last_seq = None
            self._refresh_authorized_phone_ips()

        await client.ws.send_json(
            {
                "type": "auth_ok",
                "role": client.role,
                "active_profile": self.profiles.active_name,
                "profiles": self.profiles.list_names(),
                "vigembus_available": self.xbox_backend.available,
            }
        )
        if client.role == "dashboard":
            await client.ws.send_json(
                self._latest_state.to_dict(
                    connected=self._udp_connected,
                    rtt_ms=self._rtt_ms,
                    active_profile=self.profiles.active_name,
                )
            )
            await client.ws.send_json({"type": "status", **self.status_payload()})
        else:
            await self._broadcast_status()

    # ------------------------------------------------------------------
    # Input Processing, Profile Switching, Rumble & Watchdog
    # ------------------------------------------------------------------

    async def select_profile(self, name: str) -> dict[str, Any]:
        profile = self.profiles.select_profile(name)
        self._reset_all_backends()
        self.kbm_backend.update_profile(profile)
        await self._broadcast_all(
            {
                "type": "profile_changed",
                "active_profile": self.profiles.active_name,
                "profile": profile,
            }
        )
        await self._broadcast_status()
        return profile

    def handle_udp_datagram(self, data: bytes, addr: tuple[str, int]) -> None:
        """Hot path: reject unauthorized IPs, unpack and apply to active backend immediately."""
        if addr[0] not in self._authorized_phone_ips:
            return
        try:
            state = unpack_packet(data)
        except ValueError:
            return

        if not is_newer_seq(state.seq, self._last_seq):
            return

        now = self.loop.time() if self.loop is not None else time.monotonic()
        was_connected = self._udp_connected
        prev_buttons = self._latest_state.buttons
        prev_flags = self._latest_state.flags

        self._last_seq = state.seq
        self._last_packet_time = now
        self._udp_connected = True

        if state.reset_all:
            self._reset_all_backends()
            self._latest_state = ControllerState(seq=state.seq, player_id=state.player_id, flags=state.flags)
        else:
            self._latest_state = state
            if self.profiles.active_mode() == "xbox":
                self.xbox_backend.apply_state(state)
            else:
                self.kbm_backend.apply_state(state)

        # Signal background WS broadcaster without allocating tasks on the UDP hot path.
        discrete_change = (
            not was_connected
            or state.buttons != prev_buttons
            or state.flags != prev_flags
            or state.reset_all
        )
        self._state_dirty = True
        if discrete_change:
            self._discrete_dirty = True
        if not was_connected:
            self._status_dirty = True
        if self._state_event is not None and discrete_change:
            self._state_event.set()

    def _reset_all_backends(self) -> None:
        self.xbox_backend.reset()
        self.kbm_backend.reset()

    def _schedule_rumble(self, player_id: int, large: int, small: int) -> None:
        if self.loop is None or self.loop.is_closed():
            return
        self.loop.create_task(
            self._broadcast_to_role(
                "phone",
                {"type": "rumble", "player_id": player_id, "large": large, "small": small},
            )
        )

    def _on_rumble_threadsafe(self, player_id: int, large: int, small: int) -> None:
        if self.loop is None or self.loop.is_closed():
            return
        try:
            self.loop.call_soon_threadsafe(self._schedule_rumble, player_id, large, small)
        except RuntimeError:
            pass

    async def _ws_broadcast_loop(self) -> None:
        """Broadcasts discrete state changes immediately and throttles analog updates to ~35 Hz."""
        assert self._state_event is not None
        while True:
            try:
                await asyncio.wait_for(self._state_event.wait(), timeout=_STATE_BROADCAST_INTERVAL)
            except asyncio.TimeoutError:
                pass
            self._state_event.clear()

            if self._status_dirty:
                self._status_dirty = False
                await self._broadcast_status()

            if self._state_dirty and self.loop is not None:
                now = self.loop.time()
                # Flush discrete changes immediately; throttle continuous analog updates to ~35 Hz.
                if (
                    self._discrete_dirty
                    or (now - self._last_state_bcast_time) >= _STATE_BROADCAST_INTERVAL
                    or self._last_state_bcast_time == 0.0
                ):
                    self._last_state_bcast_time = now
                    self._state_dirty = False
                    self._discrete_dirty = False
                    await self._broadcast_state()

    async def _watchdog_loop(self) -> None:
        interval = min(0.05, max(0.01, self.watchdog_timeout / 4.0))
        while True:
            await asyncio.sleep(interval)
            if self.loop is None:
                continue
            now = self.loop.time()
            if self._udp_connected and (now - self._last_packet_time) >= self.watchdog_timeout:
                logger.info("Input watchdog timeout (>%.0fms); resetting inputs.", self.watchdog_timeout * 1000)
                self._reset_all_backends()
                self._udp_connected = False
                self._last_seq = None
                self._latest_state = ControllerState()
                self._state_dirty = False
                self._discrete_dirty = False
                self._status_dirty = False
                await self._broadcast_state()
                await self._broadcast_status()

    async def _tick_loop(self) -> None:
        last_t = time.perf_counter()
        while True:
            await asyncio.sleep(0.01)
            now = time.perf_counter()
            dt = now - last_t
            last_t = now
            if self._udp_connected and self.profiles.active_mode() == "kbm":
                self.kbm_backend.tick(dt)

    async def _broadcast_state(self) -> None:
        payload = self._latest_state.to_dict(
            connected=self._udp_connected,
            rtt_ms=self._rtt_ms,
            active_profile=self.profiles.active_name,
        )
        await self._broadcast_to_role("dashboard", payload)

    async def _broadcast_status(self) -> None:
        await self._broadcast_to_role("dashboard", {"type": "status", **self.status_payload()})

    async def _broadcast_to_role(self, role: str, payload: dict[str, Any]) -> None:
        stale: list[web.WebSocketResponse] = []
        for ws, client in list(self._ws_clients.items()):
            if client.role != role:
                continue
            try:
                await ws.send_json(payload)
            except Exception:
                stale.append(ws)
        if stale:
            for ws in stale:
                self._ws_clients.pop(ws, None)
            self._refresh_authorized_phone_ips()

    async def _broadcast_all(self, payload: dict[str, Any]) -> None:
        stale: list[web.WebSocketResponse] = []
        for ws in list(self._ws_clients.keys()):
            try:
                await ws.send_json(payload)
            except Exception:
                stale.append(ws)
        if stale:
            for ws in stale:
                self._ws_clients.pop(ws, None)
            self._refresh_authorized_phone_ips()
