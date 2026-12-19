"""Keyboard and Mouse Windows SendInput backend using hardware scan codes."""

from __future__ import annotations

import ctypes
from ctypes import wintypes
import math
import sys
from typing import Any, Callable, Sequence

from ..protocol import BUTTON_MASKS, ControllerState
from .base import InputBackend

INPUT_MOUSE = 0
INPUT_KEYBOARD = 1

KEYEVENTF_EXTENDEDKEY = 0x0001
KEYEVENTF_KEYUP = 0x0002
KEYEVENTF_SCANCODE = 0x0008

MOUSEEVENTF_MOVE = 0x0001
MOUSEEVENTF_LEFTDOWN = 0x0002
MOUSEEVENTF_LEFTUP = 0x0004
MOUSEEVENTF_RIGHTDOWN = 0x0008
MOUSEEVENTF_RIGHTUP = 0x0010
MOUSEEVENTF_MIDDLEDOWN = 0x0020
MOUSEEVENTF_MIDDLEUP = 0x0040

MAPVK_VK_TO_VSC = 0

ULONG_PTR = ctypes.c_uint64 if ctypes.sizeof(ctypes.c_void_p) == 8 else ctypes.c_uint32


class MOUSEINPUT(ctypes.Structure):
    _fields_ = [
        ("dx", wintypes.LONG),
        ("dy", wintypes.LONG),
        ("mouseData", wintypes.DWORD),
        ("dwFlags", wintypes.DWORD),
        ("time", wintypes.DWORD),
        ("dwExtraInfo", ULONG_PTR),
    ]


class KEYBDINPUT(ctypes.Structure):
    _fields_ = [
        ("wVk", wintypes.WORD),
        ("wScan", wintypes.WORD),
        ("dwFlags", wintypes.DWORD),
        ("time", wintypes.DWORD),
        ("dwExtraInfo", ULONG_PTR),
    ]


class HARDWAREINPUT(ctypes.Structure):
    _fields_ = [
        ("uMsg", wintypes.DWORD),
        ("wParamL", wintypes.WORD),
        ("wParamH", wintypes.WORD),
    ]


class _INPUT_UNION(ctypes.Union):
    _fields_ = [
        ("mi", MOUSEINPUT),
        ("ki", KEYBDINPUT),
        ("hi", HARDWAREINPUT),
    ]


class INPUT(ctypes.Structure):
    _anonymous_ = ("_input",)
    _fields_ = [
        ("type", wintypes.DWORD),
        ("_input", _INPUT_UNION),
    ]


VK_CODES: dict[str, int] = {
    **{chr(c): c for c in range(ord("A"), ord("Z") + 1)},
    **{str(d): ord(str(d)) for d in range(0, 10)},
    **{f"NUMPAD{d}": 0x60 + d for d in range(0, 10)},
    "BACKSPACE": 0x08,
    "TAB": 0x09,
    "ENTER": 0x0D,
    "RETURN": 0x0D,
    "SHIFT": 0x10,
    "CTRL": 0x11,
    "ALT": 0x12,
    "PAUSE": 0x13,
    "CAPSLOCK": 0x14,
    "ESC": 0x1B,
    "ESCAPE": 0x1B,
    "SPACE": 0x20,
    "PAGEUP": 0x21,
    "PAGEDOWN": 0x22,
    "END": 0x23,
    "HOME": 0x24,
    "LEFT": 0x25,
    "UP": 0x26,
    "RIGHT": 0x27,
    "DOWN": 0x28,
    "PRINT": 0x2A,
    "SNAPSHOT": 0x2C,
    "INSERT": 0x2D,
    "DELETE": 0x2E,
    "LWIN": 0x5B,
    "RWIN": 0x5C,
    "APPS": 0x5D,
    "MULTIPLY": 0x6A,
    "ADD": 0x6B,
    "SUBTRACT": 0x6D,
    "DECIMAL": 0x6E,
    "DIVIDE": 0x6F,
    "F1": 0x70,
    "F2": 0x71,
    "F3": 0x72,
    "F4": 0x73,
    "F5": 0x74,
    "F6": 0x75,
    "F7": 0x76,
    "F8": 0x77,
    "F9": 0x78,
    "F10": 0x79,
    "F11": 0x7A,
    "F12": 0x7B,
    "NUMLOCK": 0x90,
    "SCROLLLOCK": 0x91,
    "LSHIFT": 0xA0,
    "RSHIFT": 0xA1,
    "LCTRL": 0xA2,
    "RCTRL": 0xA3,
    "LALT": 0xA4,
    "RALT": 0xA5,
    "SEMICOLON": 0xBA,
    "EQUALS": 0xBB,
    "COMMA": 0xBC,
    "MINUS": 0xBD,
    "PERIOD": 0xBE,
    "SLASH": 0xBF,
    "GRAVE": 0xC0,
    "LBRACKET": 0xDB,
    "BACKSLASH": 0xDC,
    "RBRACKET": 0xDD,
    "APOSTROPHE": 0xDE,
}

EXTENDED_VKS: frozenset[int] = frozenset(
    {
        0x21,  # PAGEUP
        0x22,  # PAGEDOWN
        0x23,  # END
        0x24,  # HOME
        0x25,  # LEFT
        0x26,  # UP
        0x27,  # RIGHT
        0x28,  # DOWN
        0x2C,  # SNAPSHOT
        0x2D,  # INSERT
        0x2E,  # DELETE
        0x5B,  # LWIN
        0x5C,  # RWIN
        0x5D,  # APPS
        0x6F,  # DIVIDE
        0x90,  # NUMLOCK
        0xA3,  # RCTRL
        0xA5,  # RALT
    }
)

_MOUSE_FLAGS: dict[str, tuple[int, int]] = {
    "left": (MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP),
    "right": (MOUSEEVENTF_RIGHTDOWN, MOUSEEVENTF_RIGHTUP),
    "middle": (MOUSEEVENTF_MIDDLEDOWN, MOUSEEVENTF_MIDDLEUP),
}
MOUSE_BUTTONS: frozenset[str] = frozenset(_MOUSE_FLAGS.keys())

# Fallback XT scan codes for testing or non-Windows environments.
_FALLBACK_SCANCODES: dict[int, int] = {
    0x1B: 0x01,  # ESC
    ord("1"): 0x02,
    ord("2"): 0x03,
    ord("3"): 0x04,
    ord("4"): 0x05,
    ord("Q"): 0x10,
    ord("W"): 0x11,
    ord("E"): 0x12,
    ord("R"): 0x13,
    ord("A"): 0x1E,
    ord("S"): 0x1F,
    ord("D"): 0x20,
    ord("C"): 0x2E,
    ord("V"): 0x2F,
    ord("Z"): 0x2C,
    ord("X"): 0x2D,
    0x20: 0x39,  # SPACE
    0x09: 0x0F,  # TAB
    0x0D: 0x1C,  # ENTER
    0x10: 0x2A,  # SHIFT
    0xA0: 0x2A,  # LSHIFT
    0xA1: 0x36,  # RSHIFT
    0x11: 0x1D,  # CTRL
    0xA2: 0x1D,  # LCTRL
    0xA3: 0x1D,  # RCTRL
    0x26: 0x48,  # UP
    0x28: 0x50,  # DOWN
    0x25: 0x4B,  # LEFT
    0x27: 0x4D,  # RIGHT
}


def _create_win32_functions() -> tuple[
    Callable[[Sequence[INPUT]], int],
    Callable[[int], int],
]:
    if sys.platform != "win32":
        return (lambda inputs: len(inputs)), (lambda vk: _FALLBACK_SCANCODES.get(vk, 0))

    user32 = ctypes.windll.user32
    user32.MapVirtualKeyW.argtypes = [wintypes.UINT, wintypes.UINT]
    user32.MapVirtualKeyW.restype = wintypes.UINT
    user32.SendInput.argtypes = [wintypes.UINT, ctypes.POINTER(INPUT), ctypes.c_int]
    user32.SendInput.restype = wintypes.UINT

    def _send(inputs: Sequence[INPUT]) -> int:
        if not inputs:
            return 0
        arr = (INPUT * len(inputs))(*inputs)
        return int(user32.SendInput(len(inputs), arr, ctypes.sizeof(INPUT)))

    def _map_vk(vk: int) -> int:
        return int(user32.MapVirtualKeyW(vk, MAPVK_VK_TO_VSC))

    return _send, _map_vk


class KbmBackend(InputBackend):
    """Translates PocketPad controller packets into Windows SendInput scan-code & mouse events."""

    def __init__(
        self,
        profile: dict[str, Any] | None = None,
        *,
        send_inputs_fn: Callable[[Sequence[INPUT]], int] | None = None,
        map_vk_fn: Callable[[int], int] | None = None,
        high_res_timer: bool | None = None,
    ) -> None:
        win_send, win_map = _create_win32_functions()
        self._send_inputs = send_inputs_fn or win_send
        self._map_vk = map_vk_fn or win_map
        self._scan_cache: dict[int, int] = {}

        self._pressed_keys: set[str] = set()
        self._pressed_mouse: set[str] = set()

        self._mouse_vx: float = 0.0
        self._mouse_vy: float = 0.0
        self._mouse_rem_x: float = 0.0
        self._mouse_rem_y: float = 0.0

        self._timer_period_active = False
        self._winmm = None
        use_timer = (send_inputs_fn is None and sys.platform == "win32") if high_res_timer is None else high_res_timer
        if use_timer and sys.platform == "win32":
            self._begin_timer_period()

        self.profile: dict[str, Any] = {}
        self.update_profile(profile or {})

    def _begin_timer_period(self) -> None:
        if self._timer_period_active:
            return
        try:
            winmm = ctypes.windll.winmm
            winmm.timeBeginPeriod.argtypes = [wintypes.UINT]
            winmm.timeBeginPeriod.restype = wintypes.UINT
            winmm.timeEndPeriod.argtypes = [wintypes.UINT]
            winmm.timeEndPeriod.restype = wintypes.UINT
            if winmm.timeBeginPeriod(1) == 0:
                self._winmm = winmm
                self._timer_period_active = True
        except Exception:
            self._timer_period_active = False

    def _end_timer_period(self) -> None:
        if self._timer_period_active and self._winmm is not None:
            try:
                self._winmm.timeEndPeriod(1)
            except Exception:
                pass
        self._timer_period_active = False

    def update_profile(self, profile: dict[str, Any]) -> None:
        self.reset()
        self.profile = dict(profile)

    def _resolve_vk(self, key_name: str) -> int | None:
        normalized = key_name.strip().upper()
        return VK_CODES.get(normalized)

    def _get_scan_code(self, vk: int) -> int:
        if vk not in self._scan_cache:
            sc = self._map_vk(vk)
            if sc == 0:
                sc = _FALLBACK_SCANCODES.get(vk, 0)
            self._scan_cache[vk] = sc
        return self._scan_cache[vk]

    def _build_key_input(self, key_name: str, *, key_up: bool) -> INPUT | None:
        vk = self._resolve_vk(key_name)
        if vk is None:
            return None

        scan_code = self._get_scan_code(vk)
        flags = KEYEVENTF_SCANCODE
        if vk in EXTENDED_VKS:
            flags |= KEYEVENTF_EXTENDEDKEY
        if key_up:
            flags |= KEYEVENTF_KEYUP

        inp = INPUT()
        inp.type = INPUT_KEYBOARD
        inp.ki = KEYBDINPUT(wVk=0, wScan=scan_code, dwFlags=flags, time=0, dwExtraInfo=0)
        return inp

    def _build_mouse_button_input(self, button: str, *, up: bool) -> INPUT | None:
        pair = _MOUSE_FLAGS.get(button.lower())
        if pair is None:
            return None
        flag = pair[1] if up else pair[0]
        inp = INPUT()
        inp.type = INPUT_MOUSE
        inp.mi = MOUSEINPUT(dx=0, dy=0, mouseData=0, dwFlags=flag, time=0, dwExtraInfo=0)
        return inp

    def _build_mouse_move_input(self, dx: int, dy: int) -> INPUT:
        inp = INPUT()
        inp.type = INPUT_MOUSE
        inp.mi = MOUSEINPUT(dx=dx, dy=dy, mouseData=0, dwFlags=MOUSEEVENTF_MOVE, time=0, dwExtraInfo=0)
        return inp

    @staticmethod
    def _normalize_stick(raw_x: int, raw_y: int) -> tuple[float, float]:
        nx = max(-1.0, min(1.0, raw_x / 32767.0))
        ny = max(-1.0, min(1.0, raw_y / 32767.0))
        return nx, ny

    def _collect_stick_actions(
        self,
        stick_cfg: dict[str, Any],
        raw_x: int,
        raw_y: int,
        deadzone: float,
        desired_keys: set[str],
    ) -> tuple[float, float] | None:
        """Process a stick config; returns (vx, vy) in pixels/sec if mouse mode."""
        stick_type = str(stick_cfg.get("type", "none")).lower()
        nx, ny = self._normalize_stick(raw_x, raw_y)
        mag = math.hypot(nx, ny)

        if stick_type in {"wasd", "arrows", "keys"}:
            if mag < deadzone:
                return None

            if stick_type == "arrows":
                up_k = stick_cfg.get("up", "UP")
                down_k = stick_cfg.get("down", "DOWN")
                left_k = stick_cfg.get("left", "LEFT")
                right_k = stick_cfg.get("right", "RIGHT")
            else:
                up_k = stick_cfg.get("up", "W")
                down_k = stick_cfg.get("down", "S")
                left_k = stick_cfg.get("left", "A")
                right_k = stick_cfg.get("right", "D")

            axis_thresh = max(0.15, deadzone)
            if ny > axis_thresh:
                desired_keys.add(str(up_k).upper())
            elif ny < -axis_thresh:
                desired_keys.add(str(down_k).upper())

            if nx > axis_thresh:
                desired_keys.add(str(right_k).upper())
            elif nx < -axis_thresh:
                desired_keys.add(str(left_k).upper())
            return None

        if stick_type == "mouse":
            if mag <= deadzone or deadzone >= 1.0:
                return (0.0, 0.0)
            rescaled = min(1.0, (mag - deadzone) / (1.0 - deadzone))
            curve = float(self.profile.get("mouse_curve", 1.4))
            curved = rescaled ** curve
            ux = nx / mag
            uy = ny / mag
            sensitivity = float(self.profile.get("mouse_sensitivity", 18.0))
            speed_px_per_sec = sensitivity * 60.0
            vx = ux * curved * speed_px_per_sec
            # Gamepad +Y is up; Windows mouse -Y is up.
            vy = -uy * curved * speed_px_per_sec
            return (vx, vy)

        return None

    def _collect_binding(
        self,
        binding: dict[str, Any] | None,
        desired_keys: set[str],
        desired_mouse: set[str],
    ) -> None:
        if not binding:
            return
        btype = str(binding.get("type", "none")).lower()
        if btype == "key" and binding.get("key"):
            desired_keys.add(str(binding["key"]).upper())
        elif btype == "mouse" and binding.get("button"):
            desired_mouse.add(str(binding["button"]).lower())

    def apply_state(self, state: ControllerState) -> None:
        desired_keys: set[str] = set()
        desired_mouse: set[str] = set()
        deadzone = float(self.profile.get("deadzone", 0.15))

        button_bindings: dict[str, dict[str, Any]] = self.profile.get("buttons", {})
        for btn_name, mask in BUTTON_MASKS.items():
            if state.buttons & mask:
                self._collect_binding(button_bindings.get(btn_name), desired_keys, desired_mouse)

        triggers_cfg: dict[str, dict[str, Any]] = self.profile.get("triggers", {})
        for trig_name, raw_val in (("lt", state.lt), ("rt", state.rt)):
            trig_cfg = triggers_cfg.get(trig_name)
            if trig_cfg:
                threshold = int(trig_cfg.get("threshold", 40))
                if raw_val >= threshold:
                    self._collect_binding(trig_cfg, desired_keys, desired_mouse)

        mouse_vx = 0.0
        mouse_vy = 0.0
        for stick_key, rx, ry in (
            ("left_stick", state.lx, state.ly),
            ("right_stick", state.rx, state.ry),
        ):
            stick_cfg = self.profile.get(stick_key)
            if stick_cfg:
                vel = self._collect_stick_actions(stick_cfg, rx, ry, deadzone, desired_keys)
                if vel is not None:
                    mouse_vx += vel[0]
                    mouse_vy += vel[1]

        self._mouse_vx = mouse_vx
        self._mouse_vy = mouse_vy
        self._sync_inputs(desired_keys, desired_mouse)

    def tick(self, dt: float) -> None:
        """Emit subpixel-accumulated relative mouse motion for dt seconds."""
        if dt <= 0 or (self._mouse_vx == 0.0 and self._mouse_vy == 0.0):
            return

        self._mouse_rem_x += self._mouse_vx * dt
        self._mouse_rem_y += self._mouse_vy * dt

        dx = int(math.trunc(self._mouse_rem_x))
        dy = int(math.trunc(self._mouse_rem_y))

        if dx != 0 or dy != 0:
            self._mouse_rem_x -= dx
            self._mouse_rem_y -= dy
            self._send_inputs([self._build_mouse_move_input(dx, dy)])

    def _sync_inputs(self, desired_keys: set[str], desired_mouse: set[str]) -> None:
        valid_keys = {k for k in desired_keys if self._resolve_vk(k) is not None}
        valid_mouse = {b for b in desired_mouse if b.lower() in _MOUSE_FLAGS}
        events: list[INPUT] = []

        for key in sorted(self._pressed_keys - valid_keys):
            inp = self._build_key_input(key, key_up=True)
            if inp is not None:
                events.append(inp)

        for btn in sorted(self._pressed_mouse - valid_mouse):
            inp = self._build_mouse_button_input(btn, up=True)
            if inp is not None:
                events.append(inp)

        for key in sorted(valid_keys - self._pressed_keys):
            inp = self._build_key_input(key, key_up=False)
            if inp is not None:
                events.append(inp)

        for btn in sorted(valid_mouse - self._pressed_mouse):
            inp = self._build_mouse_button_input(btn, up=False)
            if inp is not None:
                events.append(inp)

        self._pressed_keys = valid_keys
        self._pressed_mouse = valid_mouse

        if events:
            self._send_inputs(events)

    def reset(self) -> None:
        """Release every currently held key and mouse button and zero accumulators."""
        self._mouse_vx = 0.0
        self._mouse_vy = 0.0
        self._mouse_rem_x = 0.0
        self._mouse_rem_y = 0.0
        self._sync_inputs(set(), set())

    def close(self) -> None:
        self.reset()
        self._end_timer_period()

    def __del__(self) -> None:
        self._end_timer_period()
