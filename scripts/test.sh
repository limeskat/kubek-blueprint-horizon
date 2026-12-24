#!/usr/bin/env bash
# Local checks for the blueprint, the installer and the preparation script.
# No network access: Mojang, Horizon and npm are never contacted.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/horizon-blueprint-test.XXXXXXXX")"
trap 'rm -rf "$TMP"' EXIT

FAILED=0

run_test() {
  local name="$1" fn="$2"
  if ( "$fn" ); then
    printf 'ok   %s\n' "$name"
  else
    printf 'FAIL %s\n' "$name" >&2
    FAILED=1
  fi
}

# Assertions exit the test's subshell on the first failure, so the message
# points at the broken expectation.

assert_eq() {
  local got="$1" want="$2" what="${3:-value}"
  if [ "$got" != "$want" ]; then
    printf '  %s: got %q, want %q\n' "$what" "$got" "$want" >&2
    exit 1
  fi
}

assert_file() {
  [ -f "$1" ] || {
    printf '  missing file: %s\n' "$1" >&2
    exit 1
  }
}

assert_exec() {
  [ -x "$1" ] || {
    printf '  not executable: %s\n' "$1" >&2
    exit 1
  }
}

assert_contains() {
  case "$1" in
    *"$2"*) ;;
    *)
      printf '  %s does not contain %q\n' "${3:-text}" "$2" >&2
      exit 1
      ;;
  esac
}

assert_not_contains() {
  case "$1" in
    *"$2"*)
      printf '  %s still contains %q\n' "${3:-text}" "$2" >&2
      exit 1
      ;;
  esac
}

# --- versions.ts -----------------------------------------------------------

test_versions_resolver() {
  local out="$TMP/versions"
  mkdir -p "$out"
  (
    cd "$ROOT"
    ./node_modules/.bin/tsc versions.ts \
      --outDir "$out" \
      --module esnext \
      --target es2022 \
      --moduleResolution bundler \
      --strict \
      --skipLibCheck
  )
  mv "$out/versions.js" "$out/versions.mjs"

  cat >"$out/check.mjs" <<'JS'
import resolver from "./versions.mjs";

const RELEASES = "https://dl.playhorizon.dev/dist/releases.json";
const ARM_VERSION =
  "https://github.com/limeskat/kubek-blueprint-horizon/releases/download/nightly/horizon-arm64-version.txt";
const GITHUB_NIGHTLY =
  "https://github.com/horizon-rust/horizon/releases/download/nightly/horizon-server-linux-x86_64.tar.gz";
const ARM_ARCHIVE =
  "https://github.com/limeskat/kubek-blueprint-horizon/releases/download/nightly/horizon-server-linux-aarch64.tar.gz";
const ASSET = "horizon-server-linux-x86_64.tar.gz";

const must = (condition, message) => {
  if (!condition) {
    console.error(message);
    process.exit(1);
  }
};

const rejected = async (promise) => {
  try {
    await promise;
  } catch {
    return true;
  }
  return false;
};

const envelope = (payload) => ({
  payload: Buffer.from(JSON.stringify(payload)).toString("base64"),
  signatures: [],
});

const response = (body) => ({
  ok: true,
  status: 200,
  json: async () => body,
  text: async () => (typeof body === "string" ? body : JSON.stringify(body)),
});
const notFound = {
  ok: false,
  status: 404,
  json: async () => ({}),
  text: async () => "",
};

const ctx = (arch, routes = {}, variables = {}) => ({
  platform: { os: "linux", arch },
  variables,
  fetch: async (url) => {
    if (!(url in routes)) return notFound;
    const body = routes[url];
    if (body instanceof Error) throw body;
    return response(body);
  },
});

const officialPayload = {
  bases: ["https://dl.playhorizon.dev/{tag}/{file}"],
  tags: [
    { tag: "launcher@0.2.110", files: [{ name: "Horizon-launcher.dmg" }] },
    { tag: "nightly-2026-12-10-aaaaaaa", files: [{ name: ASSET }] },
    { tag: "nightly-2026-12-13-7ec3f5b", files: [{ name: ASSET }] },
    { tag: "nightly-2026-12-12-bbbbbbb", files: [{ name: "other.tar.gz" }] },
    { tag: "nightly-2026-12-11-ccccccc", files: [{ name: ASSET }] },
    { tag: "nightly-2026-12-13-7ec3f5b", files: [{ name: ASSET }] },
    { tag: "not-a-nightly", files: [{ name: ASSET }] },
  ],
};

const officialCtx = ctx("x64", { [RELEASES]: envelope(officialPayload) });

const listed = await resolver.listVersions(officialCtx);
must(
  JSON.stringify(listed.map((v) => v.id)) ===
    JSON.stringify([
      "nightly-2026-12-13-7ec3f5b",
      "nightly-2026-12-11-ccccccc",
      "nightly-2026-12-10-aaaaaaa",
    ]),
  `x64 versions: ${JSON.stringify(listed)}`,
);
must(listed[0].label === "Nightly 2026-12-13 · latest", `latest label: ${listed[0].label}`);
must(listed[1].label === "Nightly 2026-12-11", `label: ${listed[1].label}`);

const dated = await resolver.resolveDownload("nightly-2026-12-13-7ec3f5b", officialCtx);
must(
  dated.url ===
    "https://dl.playhorizon.dev/nightly-2026-12-13-7ec3f5b/horizon-server-linux-x86_64.tar.gz",
  `dated url: ${dated.url}`,
);
must(dated.filename === ASSET, `dated filename: ${dated.filename}`);

const legacy = await resolver.resolveDownload("nightly", officialCtx);
must(legacy.url === GITHUB_NIGHTLY, `legacy nightly url: ${legacy.url}`);

const failingCtx = ctx("x64", { [RELEASES]: new Error("network down") });
const fallback = await resolver.listVersions(failingCtx);
must(
  fallback.length === 1 && fallback[0].id === "nightly" && fallback[0].label === "Nightly (latest official)",
  `fallback: ${JSON.stringify(fallback)}`,
);
const direct = await resolver.resolveDownload("nightly-2026-12-13-7ec3f5b", failingCtx);
must(
  direct.url ===
    "https://dl.playhorizon.dev/nightly-2026-12-13-7ec3f5b/horizon-server-linux-x86_64.tar.gz",
  `direct fallback: ${direct.url}`,
);

const unlisted = await resolver.resolveDownload("nightly-2026-12-09-ddddddd", officialCtx);
must(
  unlisted.url ===
    "https://dl.playhorizon.dev/nightly-2026-12-09-ddddddd/horizon-server-linux-x86_64.tar.gz",
  `unlisted fallback: ${unlisted.url}`,
);

const noBase = {
  tags: [{ tag: "nightly-2026-12-13-7ec3f5b", files: [{ name: ASSET }] }],
  bases: [],
};
const noBaseCtx = ctx("x64", { [RELEASES]: envelope(noBase) });
const noBaseDownload = await resolver.resolveDownload("nightly-2026-12-13-7ec3f5b", noBaseCtx);
must(
  noBaseDownload.url ===
    "https://dl.playhorizon.dev/nightly-2026-12-13-7ec3f5b/horizon-server-linux-x86_64.tar.gz",
  `no-base fallback: ${noBaseDownload.url}`,
);

must(
  await rejected(resolver.resolveDownload("stable", officialCtx)),
  "an unknown x64 version is refused",
);
must(
  await rejected(resolver.resolveDownload("nightly-2026-1-1-abc", officialCtx)),
  "a malformed nightly id is refused",
);
must(
  await rejected(resolver.resolveDownload("nightly", ctx("ia32"))),
  "an unsupported architecture is refused",
);
must(
  await rejected(
    resolver.resolveDownload("nightly", {
      platform: { os: "windows", arch: "x64" },
      variables: {},
      fetch: async () => notFound,
    }),
  ),
  "a non-Linux platform is refused",
);

const custom = await resolver.resolveDownload(
  "nightly-2026-12-13-7ec3f5b",
  ctx("x64", {}, { ARCHIVE_URL: "https://example.test/custom.tar.gz" }),
);
must(custom.url === "https://example.test/custom.tar.gz", `custom url: ${custom.url}`);
must(custom.filename === "horizon-server.tar.gz", `custom filename: ${custom.filename}`);

const armCtx = ctx("arm64", {
  [ARM_VERSION]: "nightly-2026-12-13-7ec3f5b\n",
});
const armListed = await resolver.listVersions(armCtx);
must(
  JSON.stringify(armListed.map((v) => v.id)) === '["nightly-2026-12-13-7ec3f5b"]',
  `arm64 versions: ${JSON.stringify(armListed)}`,
);
must(armListed[0].label === "Nightly 2026-12-13 (ARM64)", `arm64 label: ${armListed[0].label}`);

const armFallback = await resolver.listVersions(
  ctx("arm64", { [ARM_VERSION]: new Error("404") }),
);
must(
  armFallback.length === 1 && armFallback[0].id === "nightly",
  `arm64 fallback: ${JSON.stringify(armFallback)}`,
);
const armInvalid = await resolver.listVersions(ctx("arm64", { [ARM_VERSION]: "not a version" }));
must(armInvalid.length === 1 && armInvalid[0].id === "nightly", "invalid arm64 marker falls back");

const armDated = await resolver.resolveDownload("nightly-2026-12-13-7ec3f5b", armCtx);
must(armDated.url === ARM_ARCHIVE, `arm64 dated url: ${armDated.url}`);
const armLegacy = await resolver.resolveDownload("nightly", armCtx);
must(armLegacy.url === ARM_ARCHIVE, `arm64 legacy url: ${armLegacy.url}`);
const armCustom = await resolver.resolveDownload(
  "nightly",
  ctx("arm64", {}, { ARCHIVE_URL: "https://example.test/arm-custom.tar.gz" }),
);
must(armCustom.url === "https://example.test/arm-custom.tar.gz", `arm64 custom: ${armCustom.url}`);
must(armCustom.filename === "horizon-server.tar.gz", `arm64 custom filename: ${armCustom.filename}`);
must(
  await rejected(resolver.resolveDownload("stable", armCtx)),
  "an unknown arm64 version is refused",
);

const elsewhere = await resolver.listVersions({
  platform: { os: "windows", arch: "x64" },
  variables: {},
  fetch: async () => notFound,
});
must(elsewhere.length === 0, "no versions off Linux");

const many = {
  bases: ["https://dl.playhorizon.dev/{tag}/{file}"],
  tags: Array.from({ length: 7 }, (_, i) => ({
    tag: `nightly-2026-12-${String(10 + i).padStart(2, "0")}-aaaaaaa`,
    files: [{ name: ASSET }],
  })),
};
const capped = await resolver.listVersions(ctx("x64", { [RELEASES]: envelope(many) }));
must(capped.length === 5, `cap: ${JSON.stringify(capped.map((v) => v.id))}`);
must(capped[0].id === "nightly-2026-12-16-aaaaaaa", `cap newest: ${capped[0].id}`);
JS

  ( cd "$out" && node check.mjs )
}

# --- package contents ------------------------------------------------------

test_package_contents() {
  bash "$ROOT/scripts/package.sh"
  assert_file "$ROOT/dist/horizon.kbp"

  python3 - "$ROOT/dist/horizon.kbp" "$ROOT" <<'PY'
import json
import sys
import zipfile
from pathlib import Path

archive, root = sys.argv[1], Path(sys.argv[2])
with zipfile.ZipFile(archive) as z:
    names = set(z.namelist())
    required = {
        "blueprint.json",
        "versions.ts",
        "icon.png",
        "LICENSE",
        "NOTICE",
        "HORIZON-LICENSE",
        "HORIZON-LICENSES/GPL-3.0.txt",
        "HORIZON-LICENSES/MIT.txt",
        "scripts/auto-prepare.sh",
        "scripts/install-server.sh",
    }
    missing = required - names
    assert not missing, f"missing from the .kbp: {sorted(missing)}"

    blueprint = json.loads(z.read("blueprint.json"))
    assert blueprint["version"] == "1.4.0", blueprint["version"]
    assert "offline" not in blueprint["tags"], blueprint["tags"]
    assert "gerdaroot" not in z.read("blueprint.json").decode()
    assert "Horizon-Offline-Launcher" not in z.read("versions.ts").decode()

    online = next(v for v in blueprint["variables"] if v["key"] == "ONLINE_MODE")
    assert online["default"] is True, online
    whitelist = next(v for v in blueprint["variables"] if v["key"] == "ENABLE_WHITELIST")
    assert whitelist["default"] is True, whitelist

    description = blueprint["description"]
    for word in ("horizon", "nightly", "arm64", "prepare"):
        assert word in description.lower(), (word, description)

    steps = blueprint["install"]["steps"]
    templates = [s["src"] for s in steps if s["type"] == "template"]
    assert templates.index("scripts/install-server.sh") < templates.index(
        "scripts/auto-prepare.sh"
    ), templates
    # Kubek's Change Core skips existing files, so the installed copies are
    # version-qualified to make an update actually replace the old scripts.
    dests = {s.get("dest") for s in steps if s["type"] == "template"}
    assert dests == {
        "scripts/install-server-{{GAME_VERSION}}.sh",
        "scripts/auto-prepare-{{GAME_VERSION}}.sh",
    }, dests
    chmods = {s["path"] for s in steps if s["type"] == "chmod"}
    for path in (
        "scripts/install-server-{{GAME_VERSION}}.sh",
        "scripts/auto-prepare-{{GAME_VERSION}}.sh",
    ):
        assert path in chmods, (path, chmods)
    execs = [s.get("command", "") for s in steps if s["type"] == "exec"]
    installer = [c for c in execs if "scripts/install-server-{{GAME_VERSION}}.sh" in c]
    assert installer and "horizon-server.tar.gz" in installer[0], execs
    preparer = [c for c in execs if "scripts/auto-prepare-{{GAME_VERSION}}.sh" in c]
    assert preparer, execs
    init = [c for c in execs if "./current/horizon-server init" in c]
    assert len(init) == 1, "init runs ./current/horizon-server"
    assert "Invalid world name" in init[0]

    assert blueprint["startup"]["command"] == "./current/horizon-server run"
    assert blueprint["startup"]["stop"]["value"] == "stop"

    license_text = z.read("HORIZON-LICENSE").decode()
    assert "GNU LESSER GENERAL PUBLIC LICENSE" in license_text
    assert "Version 3" in license_text
    for name in ("HORIZON-LICENSES/GPL-3.0.txt", "HORIZON-LICENSES/MIT.txt"):
        assert z.read(name).strip(), f"{name} is empty"
    assert b"MIT License" in z.read("HORIZON-LICENSES/MIT.txt")

package = json.loads((root / "package.json").read_text())
assert package["version"] == "1.4.0", package["version"]
assert package["scripts"]["test"] == "bash scripts/test.sh", package["scripts"]
lock = json.loads((root / "package-lock.json").read_text())
assert lock["version"] == "1.4.0", lock["version"]
assert lock["packages"][""]["version"] == "1.4.0", lock["packages"][""]["version"]
PY
}

# --- workflow --------------------------------------------------------------

test_workflow_config() {
  python3 - "$ROOT/.github/workflows/build-arm64.yml" <<'PY'
import sys
from pathlib import Path

path = Path(sys.argv[1])
text = path.read_text()

# Text checks work on stock runners too, where PyYAML may not be installed.
assert '- cron: "0 */6 * * *"' in text, "missing 6-hour schedule"
for trigger in ("workflow_dispatch:", "push:", "plan:", "blueprint:", "arm64:", "release:"):
    assert f"\n  {trigger}" in text, f"missing {trigger}"
for output in ("arm64: ${{ steps.decide.outputs.arm64 }}", "version: ${{ steps.upstream.outputs.version }}", "commit: ${{ steps.upstream.outputs.commit }}"):
    assert output in text, f"plan lacks {output}"
assert "needs: plan" in text
assert "if: needs.plan.outputs.arm64 == 'true'" in text
assert "needs: [plan, blueprint, arm64]" in text
assert "needs.arm64.result == 'success'" in text
assert "horizon-arm64-version.txt" in text
assert "dl.playhorizon.dev" in text
assert "repos/horizon-rust/horizon/releases/tags/nightly" in text
assert "target_commitish" in text
assert "install -y --no-install-recommends lld" in text, "missing lld install"
assert "-fuse-ld=lld" in text, "ARM64 build must link with lld"

try:
    import yaml
except ImportError:
    yaml = None
if yaml is not None:
    workflow = yaml.safe_load(text)
    # PyYAML reads the bare key `on` as boolean true (YAML 1.1).
    triggers = workflow.get("on", workflow.get(True))
    assert triggers, "workflow has no triggers"
    crons = [entry["cron"] for entry in triggers.get("schedule", [])]
    assert "0 */6 * * *" in crons, crons
    jobs = workflow["jobs"]
    assert jobs["arm64"]["needs"] == "plan", jobs["arm64"]["needs"]
    assert jobs["release"]["needs"] == ["plan", "blueprint", "arm64"], jobs["release"]["needs"]
PY
}

# --- install-server.sh -----------------------------------------------------

# make_archive <top-level|flat> <archive>
make_archive() {
  local mode="$1"
  local archive="$2"
  local work="$TMP/archive-$mode"
  local base
  rm -rf "$work"
  mkdir -p "$work"
  if [ "$mode" = "top-level" ]; then
    base="$work/horizon-server-linux-x86_64"
  else
    base="$work"
  fi
  mkdir -p "$base"
  printf '#!/bin/sh\necho server\n' >"$base/horizon-server"
  printf '#!/bin/sh\necho engine\n' >"$base/horizon-client"
  printf '#!/bin/sh\necho prepare\n' >"$base/horizon-prepare"
  printf '{}\n' >"$base/research-lock.json"
  chmod 644 "$base/horizon-server" "$base/horizon-client" "$base/horizon-prepare"
  tar -czf "$archive" -C "$work" .
}

# install_case <mode> <use default archive name?>
install_case() {
  local mode="$1" default_name="$2"
  local server="$TMP/server-$mode" archive="$TMP/$mode.tar.gz"
  make_archive "$mode" "$archive"
  mkdir -p "$server/scripts"
  cp "$ROOT/scripts/install-server.sh" "$server/scripts/"

  if [ "$default_name" = "yes" ]; then
    cp "$archive" "$server/horizon-server.tar.gz"
    ( cd "$server" && bash scripts/install-server.sh )
    archive="$server/horizon-server.tar.gz"
  else
    ( cd "$server" && bash scripts/install-server.sh "$archive" )
  fi

  assert_exec "$server/releases/nightly/horizon-server"
  assert_exec "$server/releases/nightly/horizon-engine"
  assert_exec "$server/releases/nightly/horizon-prepare"
  assert_file "$server/releases/nightly/research-lock.json"
  assert_eq "$(readlink "$server/current")" "releases/nightly" "current link"
  assert_file "$server/current/horizon-server"
  [ ! -e "$archive" ] || {
    printf '  archive was not removed: %s\n' "$archive" >&2
    exit 1
  }
  [ -z "$(find "$server" -maxdepth 1 -name '.horizon-unpack.*' -print -quit)" ] || {
    printf '  temporary folder was not removed\n' >&2
    exit 1
  }
}

test_install_server_top_level() {
  install_case top-level no
}

test_install_server_flat_default_name() {
  install_case flat yes
}

test_install_server_update_keeps_server_data() {
  local server="$TMP/server-update" archive="$TMP/update.tar.gz"
  make_archive top-level "$archive"
  mkdir -p "$server/scripts" "$server/releases/nightly" "$server/world" "$server/resources"
  cp "$ROOT/scripts/install-server.sh" "$server/scripts/"
  printf 'old\n' >"$server/releases/nightly/old-file"
  ln -s releases/nightly "$server/current"
  printf 'port = 25565\n' >"$server/server.toml"
  printf 'world\n' >"$server/world/level.dat"
  : >"$server/resources/horizon-resources.json"

  ( cd "$server" && bash scripts/install-server.sh "$archive" )

  assert_eq "$(cat "$server/server.toml")" "port = 25565" "server.toml preserved"
  assert_eq "$(cat "$server/world/level.dat")" "world" "world preserved"
  assert_file "$server/resources/horizon-resources.json"
  assert_file "$server/current/horizon-server"
  [ ! -e "$server/releases/nightly/old-file" ] || {
    printf '  old release files survived the update\n' >&2
    exit 1
  }
  assert_eq "$(readlink "$server/current")" "releases/nightly" "current link"
}

test_install_server_rejects_archive_without_server() {
  local server="$TMP/server-bad" archive="$TMP/bad.tar.gz" work="$TMP/bad"
  mkdir -p "$server/scripts" "$work"
  cp "$ROOT/scripts/install-server.sh" "$server/scripts/"
  printf 'nothing\n' >"$work/readme.txt"
  tar -czf "$archive" -C "$work" .
  if ( cd "$server" && bash scripts/install-server.sh "$archive" ) 2>"$TMP/bad.err"; then
    printf '  installer accepted an archive without horizon-server\n' >&2
    exit 1
  fi
  assert_contains "$(cat "$TMP/bad.err")" "horizon-server" "error"
}

# --- auto-prepare.sh -------------------------------------------------------

# new_server <name> -> prints the folder, with the script in scripts/
new_server() {
  local server="$TMP/prep-$1"
  mkdir -p "$server/scripts"
  cp "$ROOT/scripts/auto-prepare.sh" "$server/scripts/"
  printf '%s\n' "$server"
}

# prepared <dir>: write the completion marker Horizon uses
prepared() {
  mkdir -p "$1"
  : >"$1/horizon-resources.json"
}

# preparer_stub <dir> <--check exit code> [calls file]
# A fake horizon-prepare: --check exits with the given code, everything else 0.
preparer_stub() {
  local dir="$1" code="$2" calls="${3:-}"
  mkdir -p "$dir"
  cat >"$dir/horizon-prepare" <<EOF
#!/bin/sh
if [ -n "$calls" ]; then printf '%s\n' "\$*" >> "$calls"; fi
case " \$* " in
  *" --check "*) exit $code ;;
esac
exit 0
EOF
  chmod +x "$dir/horizon-prepare"
}

# fake_jdk -> prints a Java 25 JDK stub folder (preparation needs no network)
fake_jdk() {
  local jdk="$TMP/fake-jdk"
  if [ ! -x "$jdk/bin/java" ]; then
    mkdir -p "$jdk/bin"
    cat >"$jdk/bin/java" <<'EOF'
#!/bin/sh
echo 'openjdk version "25.0.1" 2025-01-01' >&2
EOF
    cat >"$jdk/bin/javac" <<'EOF'
#!/bin/sh
exit 0
EOF
    chmod +x "$jdk/bin/java" "$jdk/bin/javac"
  fi
  printf '%s\n' "$jdk"
}

resolves_to() {
  local link="$1" target="$2"
  [ -L "$link" ] || return 1
  [ "$(cd "$link" && pwd -P)" = "$(cd "$target" && pwd -P)" ]
}

test_auto_prepare_reuses_official_game_files() {
  local home="$TMP/home-official" server shared calls="$TMP/official-calls"
  server="$(new_server official)"
  shared="$home/.local/share/horizon/game-files/horizon-client/26.3"
  prepared "$shared"
  preparer_stub "$server" 0 "$calls"
  mkdir -p "$server/resources"
  : >"$server/resources/incomplete"

  ( cd "$server" &&
    HOME="$home" XDG_DATA_HOME= HORIZON_SHARED_RESOURCES= \
      bash scripts/auto-prepare.sh )

  resolves_to "$server/resources" "$shared" || {
    printf '  resources is not a link to the official game files\n' >&2
    exit 1
  }
  assert_contains "$(cat "$calls")" "--check" "check call"
  assert_contains "$(cat "$calls")" "$(cd "$shared" && pwd -P)" "checked folder"
}

test_auto_prepare_shared_override() {
  local home="$TMP/home-empty" server shared="$TMP/shared-picked" calls="$TMP/shared-calls"
  server="$(new_server override)"
  mkdir -p "$home"
  prepared "$shared"
  # A prepared folder under HOME must be ignored when the override is set.
  prepared "$home/.local/share/horizon/game-files/horizon-client/26.3"
  preparer_stub "$server" 0 "$calls"

  ( cd "$server" &&
    HOME="$home" XDG_DATA_HOME= HORIZON_SHARED_RESOURCES="$shared" \
      bash scripts/auto-prepare.sh )

  resolves_to "$server/resources" "$shared" || {
    printf '  resources is not a link to HORIZON_SHARED_RESOURCES\n' >&2
    exit 1
  }
  assert_contains "$(cat "$calls")" "$(cd "$shared" && pwd -P)" "checked override"
}

test_auto_prepare_keeps_prepared_resources() {
  local home="$TMP/home-fast" server calls="$TMP/fast-calls"
  mkdir -p "$home"
  server="$(new_server fast)"
  prepared "$server/resources"
  preparer_stub "$server" 0 "$calls"

  ( cd "$server" &&
    HOME="$home" XDG_DATA_HOME= HORIZON_SHARED_RESOURCES= \
      bash scripts/auto-prepare.sh )

  [ -d "$server/resources" ] && [ ! -L "$server/resources" ] || {
    printf '  a prepared ./resources was replaced\n' >&2
    exit 1
  }
  assert_contains "$(cat "$calls")" "--check" "check call"
  assert_contains "$(cat "$calls")" "$(cd "$server/resources" && pwd -P)" "checked resources"
}

test_auto_prepare_rejects_stale_resources() {
  local home="$TMP/home-stale" shared="$TMP/shared-stale" server jdk calls="$TMP/stale-calls"
  mkdir -p "$home"
  server="$(new_server stale)"
  prepared "$server/resources"
  prepared "$shared"
  printf '{}\n' >"$server/research-lock.json"
  preparer_stub "$server" 1 "$calls"
  jdk="$(fake_jdk)"

  if ( cd "$server" &&
    HOME="$home" XDG_DATA_HOME= HORIZON_SHARED_RESOURCES="$shared" JAVA_HOME="$jdk" \
      bash scripts/auto-prepare.sh ) >"$TMP/stale.log" 2>&1; then
    printf '  prepare succeeded with stale resources\n' >&2
    exit 1
  fi
  assert_contains "$(cat "$TMP/stale.log")" "incomplete or stale" "stale log"
  assert_not_contains "$(cat "$TMP/stale.log")" "already exist" "fast path"
  assert_contains "$(cat "$TMP/stale.log")" "does not pin Minecraft 26.3 metadata" "error"
  [ ! -L "$server/resources" ] || {
    printf '  a shared candidate that failed --check was linked\n' >&2
    exit 1
  }
  assert_contains "$(cat "$calls")" "--check" "check calls"
  assert_contains "$(cat "$calls")" "$(cd "$shared" && pwd -P)" "shared candidate was checked"
}

test_auto_prepare_without_preparer_fails_clearly() {
  local home="$TMP/home-missing" empty="$TMP/shared-empty" server
  mkdir -p "$home" "$empty"
  server="$(new_server missing)"

  if ( cd "$server" &&
    HOME="$home" XDG_DATA_HOME= HORIZON_SHARED_RESOURCES="$empty" \
      bash scripts/auto-prepare.sh ) 2>"$TMP/missing.err"; then
    printf '  prepare succeeded without horizon-prepare\n' >&2
    exit 1
  fi
  assert_contains "$(cat "$TMP/missing.err")" "horizon-prepare is missing" "error"
}

test_auto_prepare_uses_current_root() {
  local home="$TMP/home-root" empty="$TMP/shared-root-empty" server jdk release
  mkdir -p "$home" "$empty"
  server="$(new_server root)"
  release="$server/releases/nightly"
  mkdir -p "$release"

  # A fake Java 25 JDK: preparation must not need the network.
  jdk="$(fake_jdk)"

  # Only the current release has the preparer and the lock file. An empty lock
  # stops the script before any download, so the error proves which folder it
  # read: the one current points at, not the server root.
  printf '{}\n' >"$release/research-lock.json"
  printf '#!/bin/sh\nexit 0\n' >"$release/horizon-prepare"
  chmod +x "$release/horizon-prepare"
  ln -s releases/nightly "$server/current"

  if ( cd "$server" &&
    HOME="$home" XDG_DATA_HOME= HORIZON_SHARED_RESOURCES="$empty" JAVA_HOME="$jdk" \
      bash scripts/auto-prepare.sh ) 2>"$TMP/root.err"; then
    printf '  prepare succeeded with an empty research-lock.json\n' >&2
    exit 1
  fi
  assert_contains "$(cat "$TMP/root.err")" "does not pin Minecraft 26.3 metadata" "error"

  # Without a current link the server folder itself is the root.
  rm "$server/current"
  mv "$release/research-lock.json" "$server/research-lock.json"
  mv "$release/horizon-prepare" "$server/horizon-prepare"
  if ( cd "$server" &&
    HOME="$home" XDG_DATA_HOME= HORIZON_SHARED_RESOURCES="$empty" JAVA_HOME="$jdk" \
      bash scripts/auto-prepare.sh ) 2>"$TMP/root-flat.err"; then
    printf '  prepare succeeded with an empty research-lock.json\n' >&2
    exit 1
  fi
  assert_contains "$(cat "$TMP/root-flat.err")" "does not pin Minecraft 26.3 metadata" "error"

  assert_contains "$(cat "$ROOT/scripts/auto-prepare.sh")" '--root "$HORIZON_ROOT"' "prepare call"
}

# --- downloads -------------------------------------------------------------

test_fetch_helper_retries_transient_failure() {
  local helper="$TMP/fetch-helper.sh" bin="$TMP/fakebin" counter="$TMP/fetch-count"
  local out="$TMP/fetched/asset" entry="$TMP/fetch-entry" sum
  python3 - "$ROOT/scripts/auto-prepare.sh" "$helper" <<'PY'
import re
import sys
from pathlib import Path

text = Path(sys.argv[1]).read_text()
match = re.search(r"cat >\"\$FETCH_HELPER\" <<'FETCH'\n(.*?)\nFETCH\n", text, re.S)
assert match, "FETCH helper not found in auto-prepare.sh"
Path(sys.argv[2]).write_text(match.group(1) + "\n")
PY

  mkdir -p "$bin" "$(dirname "$out")"
  cat >"$bin/curl" <<'EOF'
#!/usr/bin/env bash
set -eu
n=0
[ ! -f "$FAKE_COUNTER" ] || n="$(cat "$FAKE_COUNTER")"
n=$((n + 1))
printf '%s' "$n" >"$FAKE_COUNTER"
[ "$n" -ge 3 ] || exit 56
dest=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    -o) dest="$2"; shift 2 ;;
    *) shift ;;
  esac
done
[ -n "$dest" ] || exit 2
printf 'ok\n' >"$dest"
EOF
  cat >"$bin/sleep" <<'EOF'
#!/bin/sh
exit 0
EOF
  chmod +x "$bin/curl" "$bin/sleep"

  sum="$(printf 'ok\n' | sha1sum | awk '{print $1}')"
  printf 'https://example.test/asset\t%s\t%s\n' "$out" "$sum" >"$entry"
  PATH="$bin:$PATH" FAKE_COUNTER="$counter" \
    bash "$helper" "$(cat "$entry")"
  assert_eq "$(cat "$out")" "ok" "downloaded file"
  assert_eq "$(cat "$counter")" "3" "download attempts"
}

# --- shell syntax ----------------------------------------------------------

test_shell_syntax() {
  local script
  for script in "$ROOT"/scripts/*.sh; do
    bash -n "$script"
  done
}

run_test "versions resolver" test_versions_resolver
run_test "package contents" test_package_contents
run_test "workflow configuration" test_workflow_config
run_test "install-server top-level archive" test_install_server_top_level
run_test "install-server flat archive with the default name" test_install_server_flat_default_name
run_test "install-server update keeps server data" test_install_server_update_keeps_server_data
run_test "install-server rejects an archive without horizon-server" test_install_server_rejects_archive_without_server
run_test "auto-prepare reuses the official game files" test_auto_prepare_reuses_official_game_files
run_test "auto-prepare honors HORIZON_SHARED_RESOURCES" test_auto_prepare_shared_override
run_test "auto-prepare keeps prepared resources" test_auto_prepare_keeps_prepared_resources
run_test "auto-prepare re-prepares stale resources" test_auto_prepare_rejects_stale_resources
run_test "auto-prepare fails clearly without the preparer" test_auto_prepare_without_preparer_fails_clearly
run_test "auto-prepare uses the current release as its root" test_auto_prepare_uses_current_root
run_test "fetch helper retries transient download failures" test_fetch_helper_retries_transient_failure
run_test "shell syntax" test_shell_syntax

if [ "$FAILED" -ne 0 ]; then
  printf 'some tests failed\n' >&2
  exit 1
fi
printf 'all tests passed\n'
