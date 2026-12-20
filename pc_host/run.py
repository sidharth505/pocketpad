"""Entry point for running the PocketPad Windows PC Host server."""

from __future__ import annotations

import argparse
import asyncio
import logging
import signal
import sys
import webbrowser

from pocketpad.protocol import DISCOVERY_PORT, HTTP_WS_PORT, INPUT_PORT
from pocketpad.server import PocketPadServer


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="PocketPad Windows PC Host Server")
    parser.add_argument("--host", default="0.0.0.0", help="Bind address (default: 0.0.0.0)")
    parser.add_argument("--discovery-port", type=int, default=DISCOVERY_PORT, help="UDP discovery port")
    parser.add_argument("--udp-port", type=int, default=INPUT_PORT, help="UDP input port")
    parser.add_argument("--ws-port", type=int, default=HTTP_WS_PORT, help="HTTP & WebSocket port")
    parser.add_argument("--token", default=None, help="Optional fixed pairing token")
    parser.add_argument("--no-browser", action="store_true", help="Do not open dashboard automatically")
    parser.add_argument("--verbose", action="store_true", help="Enable debug logging")
    return parser.parse_args(argv)


async def run_server(args: argparse.Namespace) -> None:
    server = PocketPadServer(
        host=args.host,
        discovery_port=args.discovery_port,
        udp_port=args.udp_port,
        ws_port=args.ws_port,
        token=args.token,
    )
    await server.start()

    status = server.status_payload()
    dashboard_url = f"http://127.0.0.1:{server.ws_port}"
    print("=" * 60)
    print("  PocketPad PC Host Running")
    print("=" * 60)
    print(f"  Dashboard : {dashboard_url}")
    print(f"  LAN IP    : {status['lan_ip']}")
    print(f"  UDP Disc  : :{status['discovery_port']}")
    print(f"  UDP Input : :{status['udp_port']}")
    print(f"  HTTP / WS : :{status['ws_port']}")
    print(f"  Token     : {status['token']}")
    print(f"  Pair URI  : {server.pairing_uri()}")
    print(f"  ViGEmBus  : {'Installed' if status['vigembus_available'] else 'Missing (KB/M mode works; install ViGEmBus for Xbox 360)'}")
    print(f"  Profile   : {status['active_profile']}")
    print("=" * 60)
    print("  Press Ctrl+C to stop.")

    if not args.no_browser:
        try:
            webbrowser.open(dashboard_url)
        except Exception:
            pass

    stop_event = asyncio.Event()
    loop = asyncio.get_running_loop()
    for sig_name in ("SIGINT", "SIGTERM"):
        sig = getattr(signal, sig_name, None)
        if sig is not None:
            try:
                loop.add_signal_handler(sig, stop_event.set)
            except (NotImplementedError, RuntimeError):
                pass

    try:
        await stop_event.wait()
    except asyncio.CancelledError:
        pass
    finally:
        await server.stop()


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    logging.basicConfig(
        level=logging.DEBUG if args.verbose else logging.INFO,
        format="%(asctime)s [%(levelname)s] %(name)s: %(message)s",
    )
    try:
        asyncio.run(run_server(args))
    except KeyboardInterrupt:
        pass
    except Exception as exc:
        logging.exception("PocketPad host stopped due to an error: %s", exc)
        if getattr(sys, "frozen", False):
            try:
                input("\nPress Enter to exit...")
            except EOFError:
                pass
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
