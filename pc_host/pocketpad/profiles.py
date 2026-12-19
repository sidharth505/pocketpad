"""Profile loading, selection, and persistence for PocketPad."""

from __future__ import annotations

from copy import deepcopy
import json
from pathlib import Path
import re
from typing import Any

_SAFE_NAME_RE = re.compile(r"^[A-Za-z0-9_-]{1,64}$")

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
        name = str(payload.get("name", "")).strip()
        if not _SAFE_NAME_RE.match(name):
            raise ValueError("Profile name must match ^[A-Za-z0-9_-]{1,64}$")

        mode = str(payload.get("mode", "kbm")).lower()
        if mode not in {"xbox", "kbm"}:
            raise ValueError("Profile mode must be 'xbox' or 'kbm'")

        existing = self._profiles.get(name, {})
        profile: dict[str, Any] = {
            "name": name,
            "display_name": str(payload.get("display_name") or existing.get("display_name") or name),
            "mode": mode,
            "deadzone": float(payload.get("deadzone", existing.get("deadzone", 0.15))),
            "mouse_sensitivity": float(
                payload.get("mouse_sensitivity", existing.get("mouse_sensitivity", 18.0))
            ),
            "mouse_curve": float(payload.get("mouse_curve", existing.get("mouse_curve", 1.4))),
            "left_stick": dict(payload.get("left_stick", existing.get("left_stick", {"type": "wasd"}))),
            "right_stick": dict(payload.get("right_stick", existing.get("right_stick", {"type": "mouse"}))),
            "triggers": dict(payload.get("triggers", existing.get("triggers", {}))),
            "buttons": dict(payload.get("buttons", existing.get("buttons", {}))),
        }

        target = self.profiles_dir / f"{name}.json"
        target.write_text(json.dumps(profile, indent=2) + "\n", encoding="utf-8")
        self._profiles[name] = deepcopy(profile)
        return deepcopy(profile)
