"""Transient export-time build timestamp stamping for Constants.gd."""

from contextlib import contextmanager
from datetime import datetime
import os
import re

from .tasks import ROOT

CONSTANTS_REL = os.path.join("src", "autoload", "Constants.gd")
TIMESTAMP_RE = re.compile(r'^(const\s+BUILD_TIMESTAMP\s*:\s*String\s*=\s*)"[^"]*"(.*)$', re.M)


def current_timestamp() -> str:
    """Returns local build timestamp with minute resolution."""
    return datetime.now().strftime("%Y-%m-%d %H:%M")


@contextmanager
def stamped_build_timestamp(root: str = ROOT, timestamp: str = None):
    """Temporarily sets Constants.BUILD_TIMESTAMP for an export run, then restores the original file."""
    path = os.path.join(root, CONSTANTS_REL)
    stamp = timestamp if timestamp is not None else current_timestamp()
    with open(path, "r", encoding="utf-8") as handle:
        original = handle.read()
    if not TIMESTAMP_RE.search(original):
        raise ValueError(f"BUILD_TIMESTAMP not found in {path}")
    stamped = TIMESTAMP_RE.sub(lambda m: f'{m.group(1)}"{stamp}"{m.group(2)}', original, count=1)
    with open(path, "w", encoding="utf-8") as handle:
        handle.write(stamped)
    try:
        yield stamp
    finally:
        with open(path, "w", encoding="utf-8") as handle:
            handle.write(original)
