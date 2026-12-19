"""Profile loading, selection, and persistence for PocketPad."""

from __future__ import annotations

from copy import deepcopy
import json
from pathlib import Path
import re
from typing import Any

from .backends.kbm_backend import MOUSE_BUTTONS, VK_CODES

_SAFE_NAME_RE = re.compile(r"^[A-Za-z0-9_-]{1,64}$")
_VALID_BUTTON_NAMES = frozenset(
    {"A", "B", "X", "Y", "LB", "RB", "Back", "Start", "L3", "R3", "DUp", "DDown", "DLeft", "DRight", "Guide"}
)
_VALID_STICK_TYPES = frozenset({"xbox_left_stick", "xbox_right_stick", "wasd", "arrows", "keys", "mouse", "none"})


def _clamp_float(value: Any, low: float, high: float, default: float) -> float:
    try:
        num = float(value)
    except (TypeError, ValueError):
        return default
    if num != num:  # NaN
        return default
    return max(low, min(high, num))


def _sanitize_binding(raw: Any, *, allow_xbox_trigger: bool = False) -> dict[str, Any]:
    if not isinstance(raw, dict):
        return {"type": "none"}
    btype = str(raw.get("type", "none")).lower()
    if btype == "key":
        key = str(raw.get("key", "")).upper().strip()
        if key not in VK_CODES:
            raise ValueError(f"Unsupported key binding: {key!r}")
        out: dict[str, Any] = {"type": "key", "key": key}
    elif btype == "mouse":
        btn = str(raw.get("button", "left")).lower().strip()
        if btn not in MOUSE_BUTTONS:
            raise ValueError(f"Unsupported mouse button: {btn!r}")
        out = {"type": "mouse", "button": btn}
    elif allow_xbox_trigger and btype in {"xbox_lt", "xbox_rt"}:
        out = {"type": btype}
    elif btype == "none":
        out = {"type": "none"}
    else:
        raise ValueError(f"Unsupported binding type: {btype!r}")

    if "threshold" in raw:
        try:
            thresh = int(raw["threshold"])
        except (TypeError, ValueError):
            thresh = 40
        out["threshold"] = max(1, min(255, thresh))
    return out


def _sanitize_stick(raw: Any, default_cfg: dict[str, Any]) -> dict[str, Any]:
    if not isinstance(raw, dict):
        return dict(default_cfg)
    stype = str(raw.get("type", default_cfg.get("type", "none"))).lower()
    if stype not in _VALID_STICK_TYPES:
        raise ValueError(f"Unsupported stick type: {stype!r}")
    out: dict[str, Any] = {"type": stype}
    if stype in {"wasd", "arrows", "keys"}:
        defaults = (
            {"up": "UP", "down": "DOWN", "left": "LEFT", "right": "RIGHT"}
            if stype == "arrows"
            else {"up": "W", "down": "S", "left": "A", "right": "D"}
        )
        for direction, fallback_key in defaults.items():
            key = str(raw.get(direction, fallback_key)).upper().strip()
            if key not in VK_CODES:
                raise ValueError(f"Unsupported stick key for {direction}: {key!r}")
            out[direction] = key
    return out

DEFAULT_PROFILES: dict[str, dict[str, Any]] = {
    "xbox_default": {
        "name": "xbox_default",
        "display_name": "Xbox 360 Controller",
        "mode": "xbox",
        "deadzone": 0.08,
        "mouse_sensitivity": 15.0,
        "mouse_curve": 1.2,
        "left_stick": {"type": "xbox_left_stick"},
        "right_stick": {"type": "xbox_right_stick"},
        "triggers": {
            "lt": {"type": "xbox_lt", "threshold": 30},
            "rt": {"type": "xbox_rt", "threshold": 30},
        },
        "buttons": {},
    },
    "kbm_fps": {
        "name": "kbm_fps",
        "display_name": "KBM - FPS",
        "mode": "kbm",
        "deadzone": 0.15,
        "mouse_sensitivity": 18.0,
        "mouse_curve": 1.4,
        "left_stick": {"type": "wasd", "up": "W", "down": "S", "left": "A", "right": "D"},
        "right_stick": {"type": "mouse"},
        "triggers": {
            "lt": {"type": "mouse", "button": "right", "threshold": 40},
            "rt": {"type": "mouse", "button": "left", "threshold": 40},
        },
        "buttons": {
            "A": {"type": "key", "key": "SPACE"},
            "B": {"type": "key", "key": "C"},
            "X": {"type": "key", "key": "R"},
            "Y": {"type": "key", "key": "1"},
            "LB": {"type": "key", "key": "Q"},
            "RB": {"type": "key", "key": "E"},
            "Back": {"type": "key", "key": "TAB"},
            "Start": {"type": "key", "key": "ESC"},
            "L3": {"type": "key", "key": "LSHIFT"},
            "R3": {"type": "key", "key": "V"},
            "DUp": {"type": "key", "key": "1"},
            "DDown": {"type": "key", "key": "2"},
            "DLeft": {"type": "key", "key": "3"},
            "DRight": {"type": "key", "key": "4"},
            "Guide": {"type": "none"},
        },
    },
    "kbm_platformer": {
        "name": "kbm_platformer",
        "display_name": "KBM - Platformer",
        "mode": "kbm",
        "deadzone": 0.18,
        "mouse_sensitivity": 12.0,
        "mouse_curve": 1.0,
        "left_stick": {"type": "arrows", "up": "UP", "down": "DOWN", "left": "LEFT", "right": "RIGHT"},
        "right_stick": {"type": "none"},
        "triggers": {
            "lt": {"type": "key", "key": "LSHIFT", "threshold": 40},
            "rt": {"type": "key", "key": "LCTRL", "threshold": 40},
        },
        "buttons": {
            "A": {"type": "key", "key": "SPACE"},
            "B": {"type": "key", "key": "X"},
            "X": {"type": "key", "key": "Z"},
            "Y": {"type": "key", "key": "C"},
            "LB": {"type": "key", "key": "Q"},
            "RB": {"type": "key", "key": "E"},
            "Back": {"type": "key", "key": "TAB"},
            "Start": {"type": "key", "key": "ESC"},
            "L3": {"type": "none"},
            "R3": {"type": "none"},
            "DUp": {"type": "key", "key": "UP"},
            "DDown": {"type": "key", "key": "DOWN"},
            "DLeft": {"type": "key", "key": "LEFT"},
            "DRight": {"type": "key", "key": "RIGHT"},
            "Guide": {"type": "none"},
        },
    },
}


class ProfileManager:
    """Manages built-in and user-saved JSON profiles."""

    def __init__(self, profiles_dir: Path, *, default_active: str = "xbox_default") -> None:
        self.profiles_dir = Path(profiles_dir)
        self.profiles_dir.mkdir(parents=True, exist_ok=True)
        self._profiles: dict[str, dict[str, Any]] = {}
        self.ensure_defaults()
        self.reload()
        self.active_name: str = (
            default_active if default_active in self._profiles else next(iter(self._profiles))
        )

    def ensure_defaults(self) -> None:
        for name, data in DEFAULT_PROFILES.items():
            path = self.profiles_dir / f"{name}.json"
            if not path.exists():
                path.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")

    def reload(self) -> None:
        loaded: dict[str, dict[str, Any]] = {}
        for path in sorted(self.profiles_dir.glob("*.json")):
            try:
                data = json.loads(path.read_text(encoding="utf-8"))
                name = str(data.get("name") or path.stem)
                data["name"] = name
                loaded[name] = data
            except Exception:
                continue
        if not loaded:
            loaded = deepcopy(DEFAULT_PROFILES)
        self._profiles = loaded

    def list_profiles(self) -> list[dict[str, Any]]:
        order = ["xbox_default", "kbm_fps", "kbm_platformer"]
        result: list[dict[str, Any]] = []
        for name in order:
            if name in self._profiles:
                result.append(deepcopy(self._profiles[name]))
        for name in sorted(self._profiles):
            if name not in order:
                result.append(deepcopy(self._profiles[name]))
        return result

    def list_names(self) -> list[str]:
        return [p["name"] for p in self.list_profiles()]

    def get_profile(self, name: str) -> dict[str, Any] | None:
        prof = self._profiles.get(name)
        return deepcopy(prof) if prof is not None else None

    @property
    def active_profile(self) -> dict[str, Any]:
        return deepcopy(self._profiles[self.active_name])

    def active_mode(self) -> str:
        """Fast zero-copy lookup of active profile mode ('xbox' or 'kbm') for UDP hot path."""
        return str(self._profiles[self.active_name].get("mode", "kbm"))

    def select_profile(self, name: str) -> dict[str, Any]:
        if name not in self._profiles:
            raise KeyError(f"Unknown profile: {name}")
        self.active_name = name
        return self.active_profile

    def save_profile(self, payload: dict[str, Any]) -> dict[str, Any]:
        if not isinstance(payload, dict):
            raise ValueError("Profile payload must be a JSON object")

        name = str(payload.get("name", "")).strip()
        if not _SAFE_NAME_RE.match(name):
            raise ValueError("Profile name must match ^[A-Za-z0-9_-]{1,64}$")

        mode = str(payload.get("mode", "kbm")).lower()
        if mode not in {"xbox", "kbm"}:
            raise ValueError("Profile mode must be 'xbox' or 'kbm'")

        existing = self._profiles.get(name, {})
        raw_display = str(payload.get("display_name") or existing.get("display_name") or name).strip()
        if not raw_display:
            raw_display = name
        display_name = raw_display[:64]

        raw_triggers = payload.get("triggers", existing.get("triggers", {}))
        if not isinstance(raw_triggers, dict):
            raw_triggers = {}
        triggers = {
            "lt": _sanitize_binding(raw_triggers.get("lt", {"type": "none"}), allow_xbox_trigger=True),
            "rt": _sanitize_binding(raw_triggers.get("rt", {"type": "none"}), allow_xbox_trigger=True),
        }

        raw_buttons = payload.get("buttons", existing.get("buttons", {}))
        if not isinstance(raw_buttons, dict):
            raw_buttons = {}
        buttons: dict[str, dict[str, Any]] = {}
        for btn_name, binding in raw_buttons.items():
            if btn_name not in _VALID_BUTTON_NAMES:
                raise ValueError(f"Unknown button name: {btn_name!r}")
            buttons[btn_name] = _sanitize_binding(binding)

        profile: dict[str, Any] = {
            "name": name,
            "display_name": display_name,
            "mode": mode,
            "deadzone": round(_clamp_float(payload.get("deadzone", existing.get("deadzone", 0.15)), 0.0, 0.45, 0.15), 3),
            "mouse_sensitivity": round(
                _clamp_float(payload.get("mouse_sensitivity", existing.get("mouse_sensitivity", 18.0)), 1.0, 100.0, 18.0),
                2,
            ),
            "mouse_curve": round(
                _clamp_float(payload.get("mouse_curve", existing.get("mouse_curve", 1.4)), 0.5, 4.0, 1.4), 2
            ),
            "left_stick": _sanitize_stick(
                payload.get("left_stick", existing.get("left_stick", {"type": "wasd"})),
                {"type": "wasd"},
            ),
            "right_stick": _sanitize_stick(
                payload.get("right_stick", existing.get("right_stick", {"type": "mouse"})),
                {"type": "mouse"},
            ),
            "triggers": triggers,
            "buttons": buttons,
        }

        target = self.profiles_dir / f"{name}.json"
        target.write_text(json.dumps(profile, indent=2) + "\n", encoding="utf-8")
        self._profiles[name] = deepcopy(profile)
        return deepcopy(profile)
