"""Abstract base class for PocketPad input backends."""

from __future__ import annotations

from abc import ABC, abstractmethod
from typing import Any

from ..protocol import ControllerState


class InputBackend(ABC):
    """Base interface implemented by virtual controller and KB/M backends."""

    @abstractmethod
    def apply_state(self, state: ControllerState) -> None:
        """Apply a decoded controller state to the OS/virtual device."""

    @abstractmethod
    def reset(self) -> None:
        """Release all held inputs and return axes/triggers to neutral."""

    def update_profile(self, profile: dict[str, Any]) -> None:
        """Apply updated profile mappings or sensitivity settings."""

    def tick(self, dt: float) -> None:
        """Advance continuous time-based effects (e.g. stick-to-mouse aiming)."""

    def close(self) -> None:
        """Clean up backend resources."""
        self.reset()
