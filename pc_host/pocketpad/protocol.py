"""Binary UDP protocol and discovery constants for PocketPad."""

from __future__ import annotations

from dataclasses import dataclass
import struct
from typing import Any

DISCOVERY_PORT = 55550
INPUT_PORT = 55551
HTTP_WS_PORT = 55552

DISCOVERY_REQUEST = b"POCKETPAD_DISCOVER"
PROTOCOL_VERSION = 1

PACKET_MAGIC = b"PP"
PACKET_FORMAT = "<2sIBHhhhhBBB"
PACKET_STRUCT = struct.Struct(PACKET_FORMAT)
PACKET_SIZE = PACKET_STRUCT.size  # 20 bytes

FLAG_RESET_ALL = 0x01
FLAG_KEEPALIVE = 0x02

BUTTON_BITS: dict[str, int] = {
    "A": 0,
    "B": 1,
    "X": 2,
    "Y": 3,
    "LB": 4,
    "RB": 5,
    "Back": 6,
    "Start": 7,
    "L3": 8,
    "R3": 9,
    "DUp": 10,
    "DDown": 11,
    "DLeft": 12,
    "DRight": 13,
    "Guide": 14,
}

BUTTON_MASKS: dict[str, int] = {name: (1 << bit) for name, bit in BUTTON_BITS.items()}


def _clamp_int(value: int, low: int, high: int) -> int:
    return max(low, min(high, int(value)))


@dataclass(slots=True)
class ControllerState:
    """Decoded 20-byte controller state packet."""

    seq: int = 0
    player_id: int = 0
    buttons: int = 0
    lx: int = 0
    ly: int = 0
    rx: int = 0
    ry: int = 0
    lt: int = 0
    rt: int = 0
    flags: int = 0

    def button_pressed(self, name: str) -> bool:
        """Return True if the named button bit is set."""
        mask = BUTTON_MASKS.get(name, 0)
        return bool(self.buttons & mask)

    @property
    def reset_all(self) -> bool:
        return bool(self.flags & FLAG_RESET_ALL)

    @property
    def is_keepalive(self) -> bool:
        return bool(self.flags & FLAG_KEEPALIVE)

    def to_dict(
        self,
        *,
        connected: bool = True,
        rtt_ms: float | None = None,
        active_profile: str = "",
    ) -> dict[str, Any]:
        """Serialize state for WebSocket broadcast to dashboard clients."""
        return {
            "type": "state",
            "player_id": self.player_id,
            "seq": self.seq,
            "buttons": self.buttons,
            "lx": self.lx,
            "ly": self.ly,
            "rx": self.rx,
            "ry": self.ry,
            "lt": self.lt,
            "rt": self.rt,
            "flags": self.flags,
            "connected": connected,
            "rtt_ms": rtt_ms,
            "active_profile": active_profile,
        }


def pack_packet(
    state: ControllerState | None = None,
    *,
    seq: int = 0,
    player_id: int = 0,
    buttons: int = 0,
    lx: int = 0,
    ly: int = 0,
    rx: int = 0,
    ry: int = 0,
    lt: int = 0,
    rt: int = 0,
    flags: int = 0,
) -> bytes:
    """Pack a ControllerState or field values into a 20-byte Little-Endian packet."""
    if state is not None:
        seq = state.seq
        player_id = state.player_id
        buttons = state.buttons
        lx = state.lx
        ly = state.ly
        rx = state.rx
        ry = state.ry
        lt = state.lt
        rt = state.rt
        flags = state.flags

    return PACKET_STRUCT.pack(
        PACKET_MAGIC,
        int(seq) & 0xFFFFFFFF,
        _clamp_int(player_id, 0, 255),
        int(buttons) & 0xFFFF,
        _clamp_int(lx, -32768, 32767),
        _clamp_int(ly, -32768, 32767),
        _clamp_int(rx, -32768, 32767),
        _clamp_int(ry, -32768, 32767),
        _clamp_int(lt, 0, 255),
        _clamp_int(rt, 0, 255),
        int(flags) & 0xFF,
    )


def unpack_packet(data: bytes) -> ControllerState:
    """Unpack a 20-byte Little-Endian packet into a ControllerState."""
    if len(data) != PACKET_SIZE:
        raise ValueError(f"Expected {PACKET_SIZE} bytes, got {len(data)}")

    magic, seq, player_id, buttons, lx, ly, rx, ry, lt, rt, flags = PACKET_STRUCT.unpack(data)
    if magic != PACKET_MAGIC:
        raise ValueError(f"Invalid packet magic: {magic!r}")

    return ControllerState(
        seq=seq,
        player_id=player_id,
        buttons=buttons,
        lx=lx,
        ly=ly,
        rx=rx,
        ry=ry,
        lt=lt,
        rt=rt,
        flags=flags,
    )


def is_newer_seq(seq: int, last_seq: int | None) -> bool:
    """Check whether seq is strictly newer than last_seq with uint32 wraparound."""
    if last_seq is None:
        return True
    diff = (int(seq) - int(last_seq)) & 0xFFFFFFFF
    return 0 < diff < 0x80000000
