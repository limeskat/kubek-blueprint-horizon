#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

mkdir -p dist
rm -f dist/horizon.kbp

python3 - <<'PY'
from zipfile import ZipFile, ZIP_DEFLATED

with ZipFile("dist/horizon.kbp", "w", ZIP_DEFLATED) as z:
    for name in (
        "blueprint.json",
        "versions.ts",
        "icon.png",
        "LICENSE",
        "NOTICE",
        "HORIZON-LICENSE",
    ):
        z.write(name)
PY

echo "built dist/horizon.kbp"
