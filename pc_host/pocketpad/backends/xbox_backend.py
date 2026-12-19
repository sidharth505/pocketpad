"""Virtual Xbox 360 gamepad backend using vgamepad (ViGEmBus)."""

from __future__ import annotations

import logging
from typing import Callable

from ..protocol import BUTTON_MASKS, ControllerState
from .base import InputBackend

logger = logging.getLogger(__name__)

RumbleCallback = Callable[[int, int, int], None]
_NEUTRAL_STATE_KEY = (0, 0, 0, 0, 0, 0, 0)


class XboxBackend(InputBackend):
    """Emulates an Xbox 360 controller via ViGEmBus / vgamepad."""

    def __init__(
        self,
        *,
        player_id: int = 0,
        on_rumble: RumbleCallback | None = None,
    ) -> None:
        self.player_id = player_id
        self.on_rumble = on_rumble
        self.available = False
        self.error: str | None = None
        self._vg = None
        self._gamepad = None
        self._button_map: dict[int, int] = {}
        self._last_applied: tuple[int, int, int, int, int, int, int] | None = None
        self._last_buttons: int | None = None
        self._init_gamepad()

    def _init_gamepad(self) -> None:
        try:
            import vgamepad as vg  # type: ignore

            gamepad = vg.VX360Gamepad()
            self._vg = vg
            self._gamepad = gamepad
            self._button_map = {
                BUTTON_MASKS["A"]: vg.XUSB_BUTTON.XUSB_GAMEPAD_A,
                BUTTON_MASKS["B"]: vg.XUSB_BUTTON.XUSB_GAMEPAD_B,
                BUTTON_MASKS["X"]: vg.XUSB_BUTTON.XUSB_GAMEPAD_X,
                BUTTON_MASKS["Y"]: vg.XUSB_BUTTON.XUSB_GAMEPAD_Y,
                BUTTON_MASKS["LB"]: vg.XUSB_BUTTON.XUSB_GAMEPAD_LEFT_SHOULDER,
                BUTTON_MASKS["RB"]: vg.XUSB_BUTTON.XUSB_GAMEPAD_RIGHT_SHOULDER,
                BUTTON_MASKS["Back"]: vg.XUSB_BUTTON.XUSB_GAMEPAD_BACK,
                BUTTON_MASKS["Start"]: vg.XUSB_BUTTON.XUSB_GAMEPAD_START,
                BUTTON_MASKS["L3"]: vg.XUSB_BUTTON.XUSB_GAMEPAD_LEFT_THUMB,
                BUTTON_MASKS["R3"]: vg.XUSB_BUTTON.XUSB_GAMEPAD_RIGHT_THUMB,
                BUTTON_MASKS["DUp"]: vg.XUSB_BUTTON.XUSB_GAMEPAD_DPAD_UP,
                BUTTON_MASKS["DDown"]: vg.XUSB_BUTTON.XUSB_GAMEPAD_DPAD_DOWN,
                BUTTON_MASKS["DLeft"]: vg.XUSB_BUTTON.XUSB_GAMEPAD_DPAD_LEFT,
                BUTTON_MASKS["DRight"]: vg.XUSB_BUTTON.XUSB_GAMEPAD_DPAD_RIGHT,
                BUTTON_MASKS["Guide"]: vg.XUSB_BUTTON.XUSB_GAMEPAD_GUIDE,
            }
            try:
                gamepad.register_notification(callback_function=self._handle_rumble)
            except Exception as exc:
                logger.warning("Failed to register ViGEmBus rumble callback: %s", exc)
            self.available = True
            self.error = None
        except Exception as exc:
            self.available = False
            self.error = str(exc)
            self._gamepad = None
            logger.warning(
                "ViGEmBus / vgamepad unavailable (%s). Falling back to KB/M mode when active.",
                exc,
            )

    def _handle_rumble(
        self,
        _client: object,
        _target: object,
        large_motor: int,
        small_motor: int,
        _led_number: int,
        _user_data: object,
    ) -> None:
        if self.on_rumble is not None:
            try:
                self.on_rumble(
                    self.player_id,
                    max(0, min(255, int(large_motor))),
                    max(0, min(255, int(small_motor))),
                )
            except Exception:
                logger.exception("Error in rumble callback")

    def apply_state(self, state: ControllerState) -> None:
        if not self.available or self._gamepad is None:
            return

        state_key = (
            state.buttons,
            state.lx,
            state.ly,
            state.rx,
            state.ry,
            state.lt,
            state.rt,
        )
        # Skip redundant ViGEmBus ioctls on unchanged keepalive packets.
        if state_key == self._last_applied:
            return

        gamepad = self._gamepad
        buttons = state.buttons
        if buttons != self._last_buttons:
            for mask, xusb_btn in self._button_map.items():
                if buttons & mask:
                    gamepad.press_button(button=xusb_btn)
                else:
                    gamepad.release_button(button=xusb_btn)
            self._last_buttons = buttons

        gamepad.left_joystick(x_value=state.lx, y_value=state.ly)
        gamepad.right_joystick(x_value=state.rx, y_value=state.ry)
        gamepad.left_trigger(value=state.lt)
        gamepad.right_trigger(value=state.rt)
        gamepad.update()
        self._last_applied = state_key

    def reset(self) -> None:
        if not self.available or self._gamepad is None:
            return
        if self._last_applied == _NEUTRAL_STATE_KEY:
            return
        try:
            self._gamepad.reset()
            self._gamepad.update()
            self._last_applied = _NEUTRAL_STATE_KEY
            self._last_buttons = 0
        except Exception:
            logger.exception("Failed to reset Xbox gamepad")

    def close(self) -> None:
        self.reset()
        if self._gamepad is not None:
            try:
                self._gamepad.unregister_notification()
            except Exception:
                pass
            self._gamepad = None
