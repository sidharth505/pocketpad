"""Pytest configuration ensuring pc_host is importable."""

from pathlib import Path
import sys

PC_HOST_DIR = Path(__file__).resolve().parent.parent
if str(PC_HOST_DIR) not in sys.path:
    sys.path.insert(0, str(PC_HOST_DIR))
