#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

mkdir -p dist
rm -f dist/horizon.kbp

python3 - <<'PY'
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED

ROOT_FILES = (
    "blueprint.json",
    "versions.ts",
    "icon.png",
    "LICENSE",
    "NOTICE",
    "HORIZON-LICENSE",
    "HORIZON-LICENSES/GPL-3.0.txt",
    "HORIZON-LICENSES/MIT.txt",
)
# Kubek's `template` install step reads these from the extracted .kbp.
RUNTIME_SCRIPTS = ("scripts/auto-prepare.sh", "scripts/install-server.sh")

with ZipFile("dist/horizon.kbp", "w", ZIP_DEFLATED) as z:
    for name in (*ROOT_FILES, *RUNTIME_SCRIPTS):
        path = Path(name)
        if not path.is_file():
            raise SystemExit(f"missing package file: {name}")
        # ZipFile.write keeps the file's Unix mode, so a 0755 script stays
        # executable after extraction (the blueprint also chmods it).
        z.write(path, name)
PY

echo "built dist/horizon.kbp"
