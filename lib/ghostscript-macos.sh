#!/bin/bash
# Included in the guest provisioning and post-reboot verification scripts.

verify_ghostscript() {
  local prefix
  prefix="$(brew --prefix)" || return
  python3 - "$GHOSTSCRIPT_VERSION" "$prefix/share/ghostscript/iccprofiles" <<'PY'
from pathlib import Path
import subprocess
import sys

expected, directory = sys.argv[1:]
try:
    actual = subprocess.check_output(["gs", "--version"], text=True).strip()
    if actual != expected:
        raise ValueError(f"Expected Ghostscript {expected}; found {actual}")
    for name, color_space in (("default_cmyk.icc", b"CMYK"), ("srgb.icc", b"RGB ")):
        profile = Path(directory) / name
        if not profile.is_file():
            raise ValueError(f"Missing ICC profile: {name}")
        size = profile.stat().st_size
        with profile.open("rb") as file:
            header = file.read(128)
        if (not 132 <= size <= 16 * 1024 * 1024 or len(header) != 128
                or int.from_bytes(header[:4], "big") != size
                or header[16:20] != color_space or header[36:40] != b"acsp"):
            raise ValueError(f"Invalid ICC profile: {name}")
except (OSError, ValueError, subprocess.SubprocessError) as error:
    print(error, file=sys.stderr)
    sys.exit(1)
print(f"CHECK ghostscript OK: {actual} with verified RGB and CMYK ICC profiles")
PY
}
