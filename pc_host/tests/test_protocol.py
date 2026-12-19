"""Unit tests for PocketPad 20-byte binary protocol and sequence wraparound."""

import struct

import pytest

from pocketpad.protocol import (
    BUTTON_BITS,
    BUTTON_MASKS,
    FLAG_KEEPALIVE,
    FLAG_RESET_ALL,
    PACKET_FORMAT,
    PACKET_SIZE,
    ControllerState,
    is_newer_seq,
    pack_packet,
    unpack_packet,
)


def test_packet_size_and_format() -> None:
    assert PACKET_SIZE == 20
    assert struct.calcsize(PACKET_FORMAT) == 20


def test_pack_unpack_roundtrip() -> None:
    all_buttons = sum(BUTTON_MASKS.values())
    original = ControllerState(
        seq=123456789,
        player_id=2,
        buttons=all_buttons,
        lx=-32768,
        ly=32767,
        rx=12345,
        ry=-23456,
        lt=200,
        rt=255,
        flags=FLAG_RESET_ALL | FLAG_KEEPALIVE,
    )
    raw = pack_packet(original)
    assert len(raw) == 20
    assert raw[:2] == b"PP"

    decoded = unpack_packet(raw)
    assert decoded == original
    for name in BUTTON_BITS:
        assert decoded.button_pressed(name) is True
    assert decoded.reset_all is True
    assert decoded.is_keepalive is True


def test_pack_clamps_out_of_range_values() -> None:
    raw = pack_packet(seq=1, player_id=999, lx=-50000, ly=50000, lt=-10, rt=300)
    decoded = unpack_packet(raw)
    assert decoded.player_id == 255
    assert decoded.lx == -32768
    assert decoded.ly == 32767
    assert decoded.lt == 0
    assert decoded.rt == 255


def test_unpack_rejects_invalid_size_or_magic() -> None:
    with pytest.raises(ValueError):
        unpack_packet(b"PP" + b"\x00" * 17)
    with pytest.raises(ValueError):
        unpack_packet(b"XX" + b"\x00" * 18)


def test_monotonic_seq_with_uint32_wraparound() -> None:
    assert is_newer_seq(0, None) is True
    assert is_newer_seq(1, 0) is True
    assert is_newer_seq(1, 1) is False
    assert is_newer_seq(4, 5) is False

    # Wraparound from 0xFFFFFFFE -> 0xFFFFFFFF -> 0 -> 1
    assert is_newer_seq(0xFFFFFFFF, 0xFFFFFFFE) is True
    assert is_newer_seq(0, 0xFFFFFFFF) is True
    assert is_newer_seq(5, 0xFFFFFFFC) is True

    # Out-of-order pre-wrap packet rejected after wraparound
    assert is_newer_seq(0xFFFFFFFF, 0) is False
    assert is_newer_seq(0xFFFFFFFE, 1) is False
