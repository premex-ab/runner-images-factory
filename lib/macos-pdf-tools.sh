#!/bin/bash
# Runs inside the image guest, not on the host. Both provisioning and verification
# use the same strict functional contract. Verification performs no installation.
set -euo pipefail
: "${GHOSTSCRIPT_VERSION:?Set GHOSTSCRIPT_VERSION}"
: "${POPPLER_VERSION:?Set POPPLER_VERSION}"
mode="${1:?Expected install or verify}"
[[ "$mode" = install || "$mode" = verify ]] || exit 2
eval "$(/opt/homebrew/bin/brew shellenv)"
export GHOSTSCRIPT_VERSION POPPLER_VERSION
probe=$(mktemp -d)
trap 'rm -rf "$probe"' EXIT
validate() {
  python3 - "$(brew --prefix)/share/ghostscript/iccprofiles" <<'PY' || return 1
import os
from pathlib import Path
import subprocess
import sys

def require(condition, description):
    if not condition:
        raise ValueError(description)

try:
    gs = subprocess.check_output(["gs", "--version"], text=True).strip()
    require(gs == os.environ["GHOSTSCRIPT_VERSION"], f"Unexpected Ghostscript version: {gs}")
    for executable in ("pdfinfo", "pdftotext", "pdftoppm"):
        result = subprocess.check_output([executable, "-v"], text=True, stderr=subprocess.STDOUT)
        expected = executable + " version " + os.environ["POPPLER_VERSION"]
        require(result.splitlines()[0] == expected, f"Unexpected {executable} version")
    for name, space in (("default_cmyk.icc", b"CMYK"), ("srgb.icc", b"RGB ")):
        path = Path(sys.argv[1]) / name
        require(path.is_file() and 132 <= path.stat().st_size <= 16 * 1024 * 1024, f"Invalid ICC: {name}")
        data = path.read_bytes()
        require(int.from_bytes(data[:4], "big") == len(data) and data[16:20] == space
                and data[36:40] == b"acsp", f"Invalid ICC: {name}")
except (OSError, ValueError, subprocess.CalledProcessError) as error:
    print(error, file=sys.stderr)
    sys.exit(1)
PY
  # The binaries can report versions while a linked library/font is broken.
  gs -q -dSAFER -dBATCH -dNOPAUSE -sDEVICE=pdfwrite -sOutputFile="$probe/probe.pdf" \
    -c '/Helvetica findfont 12 scalefont setfont 72 720 moveto (Runner PDF tool check) show showpage' || return 1
  pdfinfo "$probe/probe.pdf" > "$probe/info" || return 1
  grep -Eq '^Pages:[[:space:]]+1$' "$probe/info" || return 1
  pdftotext "$probe/probe.pdf" "$probe/text" || return 1
  grep -Fq 'Runner PDF tool check' "$probe/text" || return 1
  pdftoppm -f 1 -l 1 -r 20 -singlefile -png "$probe/probe.pdf" "$probe/page" || return 1
  test -s "$probe/page.png" || return 1
}

if [[ "$mode" = install ]] && ! validate; then
  brew update --quiet
  export HOMEBREW_NO_AUTO_UPDATE=1
  # Fail closed if the moving Homebrew formula no longer offers the reviewed
  # version. Do not silently bake a new PDF rendering engine.
  brew info --json=v2 ghostscript poppler | python3 -c '
import json, os, sys
expected = {"ghostscript": os.environ["GHOSTSCRIPT_VERSION"], "poppler": os.environ["POPPLER_VERSION"]}
actual = {formula["name"]: formula["versions"]["stable"] for formula in json.load(sys.stdin)["formulae"]}
if actual != expected:
    sys.exit(f"Review PDF tool version pins before rebuilding: expected {expected}, Homebrew offers {actual}")
'
  for formula in ghostscript poppler; do
    if brew list --versions "$formula" >/dev/null 2>&1; then
      brew reinstall "$formula"
    else
      brew install "$formula"
    fi
  done
fi
validate
echo "CHECK pdf-tools OK: Ghostscript $GHOSTSCRIPT_VERSION + Poppler $POPPLER_VERSION, ICCs, PDF write/text/render"
