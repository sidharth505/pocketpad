"""Unit tests for the Windows SendInput Keyboard & Mouse backend."""

from pocketpad.backends.kbm_backend import (
    INPUT,
    INPUT_KEYBOARD,
    INPUT_MOUSE,
    KEYEVENTF_EXTENDEDKEY,
    KEYEVENTF_KEYUP,
    KEYEVENTF_SCANCODE,
    MOUSEEVENTF_LEFTDOWN,
    MOUSEEVENTF_LEFTUP,
    MOUSEEVENTF_MOVE,
    MOUSEEVENTF_RIGHTDOWN,
    MOUSEEVENTF_RIGHTUP,
    KbmBackend,
)
from pocketpad.profiles import DEFAULT_PROFILES
from pocketpad.protocol import BUTTON_MASKS, ControllerState

FAKE_SCANCODES = {
    ord("W"): 0x11,
    ord("A"): 0x1E,
    ord("S"): 0x1F,
    ord("D"): 0x20,
    ord("1"): 0x02,
    0x20: 0x39,  # SPACE
    0x25: 0x4B,  # LEFT
    0x26: 0x48,  # UP
    0x27: 0x4D,  # RIGHT
    0x28: 0x50,  # DOWN
}


def make_backend(profile_name: str = "kbm_fps"):
    captured: list[INPUT] = []

    def fake_send(inputs):
        captured.extend(inputs)
        return len(inputs)

    backend = KbmBackend(
        DEFAULT_PROFILES[profile_name],
        send_inputs_fn=fake_send,
        map_vk_fn=lambda vk: FAKE_SCANCODES.get(vk, 0x10),
    )
    return backend, captured


def test_button_press_and_release_uses_scancodes() -> None:
    backend, captured = make_backend("kbm_fps")

    backend.apply_state(ControllerState(seq=1, buttons=BUTTON_MASKS["A"]))
    assert len(captured) == 1
    ev = captured[0]
    assert ev.type == INPUT_KEYBOARD
    assert ev.ki.wVk == 0
    assert ev.ki.wScan == 0x39
    assert ev.ki.dwFlags == KEYEVENTF_SCANCODE

    captured.clear()
    backend.apply_state(ControllerState(seq=2, buttons=0))
    assert len(captured) == 1
    rel = captured[0]
    assert rel.type == INPUT_KEYBOARD
    assert rel.ki.wScan == 0x39
    assert rel.ki.dwFlags == (KEYEVENTF_SCANCODE | KEYEVENTF_KEYUP)


def test_extended_key_flag_for_arrows() -> None:
    backend, captured = make_backend("kbm_platformer")

    backend.apply_state(ControllerState(seq=1, ly=32767))  # Left stick up -> UP arrow
    assert len(captured) == 1
    ev = captured[0]
    assert ev.type == INPUT_KEYBOARD
    assert ev.ki.wScan == 0x48
    assert (ev.ki.dwFlags & KEYEVENTF_EXTENDEDKEY) != 0
    assert (ev.ki.dwFlags & KEYEVENTF_SCANCODE) != 0


def test_left_stick_wasd_deadzone_and_diagonals() -> None:
    backend, captured = make_backend("kbm_fps")

    # Within deadzone (0.15) -> no keys emitted
    backend.apply_state(ControllerState(seq=1, lx=2500, ly=2500))
    assert captured == []

    # Diagonal Up + Right -> W and D pressed
    backend.apply_state(ControllerState(seq=2, lx=30000, ly=30000))
    scans = {(ev.ki.wScan, bool(ev.ki.dwFlags & KEYEVENTF_KEYUP)) for ev in captured}
    assert scans == {(0x11, False), (0x20, False)}

    # Holding same direction emits no duplicate events
    captured.clear()
    backend.apply_state(ControllerState(seq=3, lx=31000, ly=31000))
    assert captured == []

    # Return to neutral -> W and D released
    backend.apply_state(ControllerState(seq=4, lx=0, ly=0))
    rel_scans = {(ev.ki.wScan, bool(ev.ki.dwFlags & KEYEVENTF_KEYUP)) for ev in captured}
    assert rel_scans == {(0x11, True), (0x20, True)}


def test_shared_key_binding_does_not_release_early() -> None:
    backend, captured = make_backend("kbm_fps")
    # In kbm_fps both Y and DUp map to "1"
    backend.apply_state(ControllerState(seq=1, buttons=BUTTON_MASKS["Y"] | BUTTON_MASKS["DUp"]))
    assert len(captured) == 1
    assert captured[0].ki.wScan == 0x02

    # Release Y while DUp remains held -> "1" must NOT be released
    captured.clear()
    backend.apply_state(ControllerState(seq=2, buttons=BUTTON_MASKS["DUp"]))
    assert captured == []

    # Release DUp -> now "1" releases
    backend.apply_state(ControllerState(seq=3, buttons=0))
    assert len(captured) == 1
    assert captured[0].ki.dwFlags & KEYEVENTF_KEYUP


def test_right_stick_subpixel_mouse_movement_and_y_inversion() -> None:
    backend, captured = make_backend("kbm_fps")
    # Moderate right-up deflection
    backend.apply_state(ControllerState(seq=1, rx=16384, ry=16384))

    # Multiple small ticks accumulate fractional pixels smoothly
    for _ in range(5):
        backend.tick(0.002)

    moves = [ev for ev in captured if ev.type == INPUT_MOUSE and ev.mi.dwFlags == MOUSEEVENTF_MOVE]
    assert len(moves) >= 1
    total_dx = sum(m.mi.dx for m in moves)
    total_dy = sum(m.mi.dy for m in moves)
    assert total_dx > 0
    assert total_dy < 0  # Gamepad +Y (up) maps to Windows mouse -Y (up)


def test_triggers_and_full_reset() -> None:
    backend, captured = make_backend("kbm_fps")
    backend.apply_state(
        ControllerState(
            seq=1,
            buttons=BUTTON_MASKS["A"],
            lx=-32768,
            lt=200,
            rt=200,
        )
    )
    mouse_downs = {ev.mi.dwFlags for ev in captured if ev.type == INPUT_MOUSE}
    assert MOUSEEVENTF_LEFTDOWN in mouse_downs
    assert MOUSEEVENTF_RIGHTDOWN in mouse_downs

    captured.clear()
    backend.reset()
    key_ups = {ev.ki.wScan for ev in captured if ev.type == INPUT_KEYBOARD and (ev.ki.dwFlags & KEYEVENTF_KEYUP)}
    mouse_ups = {ev.mi.dwFlags for ev in captured if ev.type == INPUT_MOUSE}
    assert key_ups == {0x39, 0x1E}  # SPACE and A released
    assert mouse_ups == {MOUSEEVENTF_LEFTUP, MOUSEEVENTF_RIGHTUP}


def test_input_struct_size_and_profile_key_parity() -> None:
    import ctypes
    from pocketpad.backends.kbm_backend import VK_CODES, _MOUSE_FLAGS

    if ctypes.sizeof(ctypes.c_void_p) == 8:
        assert ctypes.sizeof(INPUT) == 40

    for prof_name in ("kbm_fps", "kbm_platformer"):
        prof = DEFAULT_PROFILES[prof_name]
        for stick_key in ("left_stick", "right_stick"):
            stick = prof.get(stick_key, {})
            if stick.get("type") in {"wasd", "arrows", "keys"}:
                for dir_key in ("up", "down", "left", "right"):
                    if dir_key in stick:
                        assert str(stick[dir_key]).upper() in VK_CODES

        for trig_cfg in prof.get("triggers", {}).values():
            if trig_cfg.get("type") == "key":
                assert str(trig_cfg["key"]).upper() in VK_CODES
            elif trig_cfg.get("type") == "mouse":
                assert str(trig_cfg["button"]).lower() in _MOUSE_FLAGS

        for btn_cfg in prof.get("buttons", {}).values():
            if btn_cfg.get("type") == "key":
                assert str(btn_cfg["key"]).upper() in VK_CODES
            elif btn_cfg.get("type") == "mouse":
                assert str(btn_cfg["button"]).lower() in _MOUSE_FLAGS

