#!/usr/bin/env bash
# Prepare Horizon's Minecraft 26.3 resources on the host at install time.
#
# Nothing of Mojang's is stored in this repository or in the .kbp: the client jar,
# server jar, libraries and asset objects are downloaded from Mojang's own servers
# into a temporary folder and removed when the preparation finishes.
#
# Java 25 is reused when the host already has a JDK. Only when no usable Java 25
# is found does the script download Eclipse Temurin JDK 25 into the temporary folder.
set -euo pipefail

MC_VERSION="26.3"
JAVA_MAJOR="25"
VERSION_MANIFEST_URL="https://piston-meta.mojang.com/mc/game/version_manifest_v2.json"
ASSET_OBJECT_URL="https://resources.download.minecraft.net"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$SERVER_DIR"

# The Horizon programs live in the release `current` points at (the official
# install layout), or in the server folder itself for older installs.
HORIZON_ROOT="$SERVER_DIR"
if [ -e "$SERVER_DIR/current" ]; then
  HORIZON_ROOT="$(cd "$SERVER_DIR/current" && pwd -P)"
fi

TMP_ROOT=""
RESOLVED_JAVA_HOME=""

WGET_HTTPS_ONLY=""
if command -v wget >/dev/null 2>&1; then
  case "$(wget --help 2>&1 || true)" in
    *--https-only*) WGET_HTTPS_ONLY="--https-only" ;;
  esac
fi
export WGET_HTTPS_ONLY

log() {
  printf '[horizon-prepare] %s\n' "$*"
}

warn() {
  printf '[horizon-prepare] WARNING: %s\n' "$*" >&2
}

die() {
  printf '[horizon-prepare] ERROR: %s\n' "$*" >&2
  exit 1
}

trap 'if [ -n "${TMP_ROOT:-}" ] && [ -d "$TMP_ROOT" ]; then rm -rf "$TMP_ROOT"; fi' EXIT

# A folder is reusable only when Horizon's own preparer accepts it: the marker
# alone can come from an older game version or resources schema, and the
# engine then fails with a missing table. `--check` runs no Java and reads no
# game files.
resources_complete() {
  local dir="$1" abs
  [ -f "$dir/horizon-resources.json" ] || return 1
  [ -x "$HORIZON_ROOT/horizon-prepare" ] || return 1
  abs="$(cd "$dir" && pwd -P)" || return 1
  "$HORIZON_ROOT/horizon-prepare" --check --root "$HORIZON_ROOT" --output "$abs" \
    >/dev/null 2>&1
}

if resources_complete "./resources"; then
  log "Prepared Minecraft ${MC_VERSION} resources already exist in ./resources; nothing to do."
  exit 0
fi
if [ -f "./resources/horizon-resources.json" ]; then
  log "Prepared resources are incomplete or stale for this Horizon build; preparing again."
fi

# A prepared folder elsewhere on this host can be reused instead of downloaded
# again. The official installer keeps its game files in
# game-files/horizon-client/<version> under the user's data folder; older
# launchers used .local/horizon-client/<version>. HORIZON_SHARED_RESOURCES
# replaces the whole search with one folder.
shared_candidates() {
  if [ -n "${HORIZON_SHARED_RESOURCES:-}" ]; then
    printf '%s\n' "$HORIZON_SHARED_RESOURCES"
    return 0
  fi
  printf '%s\n' "/data/.local/horizon-client/${MC_VERSION}"
  printf '%s\n' "${XDG_DATA_HOME:-${HOME:-/nonexistent}/.local/share}/horizon/game-files/horizon-client/${MC_VERSION}"
  printf '%s\n' "${HOME:-/nonexistent}/.local/share/horizon/game-files/horizon-client/${MC_VERSION}"
}

seen=""
while IFS= read -r candidate; do
  [ -n "$candidate" ] || continue
  case " $seen " in
    *" $candidate "*) continue ;;
  esac
  seen="$seen $candidate"
  [ -d "$candidate" ] || continue
  resources_complete "$candidate" || continue
  candidate="$(cd "$candidate" && pwd -P)"
  rm -rf "./resources"
  ln -s "$candidate" "./resources"
  log "Using the prepared Minecraft ${MC_VERSION} resources in ${candidate}."
  exit 0
done <<<"$(shared_candidates)"

# A link that did not validate above is stale. Drop it so the preparation
# writes a fresh folder here instead of through the link into the shared one.
if [ -L "./resources" ] && [ -x "$HORIZON_ROOT/horizon-prepare" ]; then
  rm -f "./resources"
fi

[ -f "$HORIZON_ROOT/horizon-prepare" ] || die "horizon-prepare is missing; reinstall the Horizon server first."
[ -f "$HORIZON_ROOT/research-lock.json" ] || die "research-lock.json is missing; reinstall the Horizon server first."
chmod +x "$HORIZON_ROOT/horizon-prepare" 2>/dev/null || true
[ -x "$HORIZON_ROOT/horizon-prepare" ] || die "horizon-prepare is not executable."

# --- Temporary workspace ---------------------------------------------------

TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/horizon-prepare.XXXXXXXX")" ||
  die "Could not create a temporary folder."
log "Using temporary folder ${TMP_ROOT}."

# --- Java 25 ---------------------------------------------------------------

java_major_of() {
  local java="$1" text version first second
  [ -x "$java" ] || return 1
  text="$("$java" -version 2>&1)" || return 1
  version="$(printf '%s\n' "$text" |
    sed -n 's/.*version "\([0-9][0-9]*\)[^"]*".*/\1/p' | head -n 1)"
  [ -n "$version" ] || return 1
  if [ "$version" = "1" ]; then
    second="$(printf '%s\n' "$text" |
      sed -n 's/.*version "1\.\([0-9][0-9]*\)[^"]*".*/\1/p' | head -n 1)"
    version="$second"
  fi
  first="$version"
  case "$first" in
    ''|*[!0-9]*) return 1 ;;
  esac
  printf '%s\n' "$first"
}

java_home_for_binary() {
  local java="$1" real
  real="$java"
  if command -v readlink >/dev/null 2>&1; then
    real="$(readlink -f "$java" 2>/dev/null || printf '%s' "$java")"
  fi
  printf '%s\n' "$(cd "$(dirname "$real")/.." && pwd -P)"
}

consider_java_home() {
  local home="$1" major
  [ -n "$home" ] && [ -d "$home" ] && [ -x "$home/bin/java" ] || return 1
  major="$(java_major_of "$home/bin/java")" || return 1
  [ "$major" -ge "$JAVA_MAJOR" ] || return 1

  # Preparation compiles Horizon's exporter sources unless the archive already
  # ships a matching exporters/ bundle. A JDK is preferred over a bare runtime.
  if [ -x "$home/bin/javac" ] || [ -f "$HORIZON_ROOT/exporters/manifest.json" ]; then
    RESOLVED_JAVA_HOME="$(cd "$home" && pwd -P)"
    return 0
  fi
  if [ -z "${RESOLVED_JAVA_RUNTIME_HOME:-}" ]; then
    RESOLVED_JAVA_RUNTIME_HOME="$(cd "$home" && pwd -P)"
  fi
  return 1
}

try_existing_java() {
  local candidate java
  RESOLVED_JAVA_RUNTIME_HOME=""

  consider_java_home "${JAVA_HOME:-}" && return 0

  if command -v java >/dev/null 2>&1; then
    java="$(command -v java)"
    consider_java_home "$(java_home_for_binary "$java")" && return 0
  fi

  # Java installs that are neither JAVA_HOME nor on PATH, common on servers.
  for candidate in \
    /usr/lib/jvm/* \
    /usr/java/* \
    /usr/local/lib/jvm/* \
    /opt/java/* \
    /opt/*jdk* \
    "${HOME:-/nonexistent}/.jdks"/* \
    "${HOME:-/nonexistent}/.sdkman/candidates/java"/*; do
    [ -d "$candidate" ] || continue
    consider_java_home "$candidate" && return 0
  done

  # A Java 25 runtime is enough when the server archive already has the
  # precompiled exporter bundle; otherwise download a full JDK below.
  if [ -n "${RESOLVED_JAVA_RUNTIME_HOME:-}" ] && [ -f "$HORIZON_ROOT/exporters/manifest.json" ]; then
    RESOLVED_JAVA_HOME="$RESOLVED_JAVA_RUNTIME_HOME"
    return 0
  fi
  return 1
}

download_file() {
  local url="$1" dest="$2" attempt=1
  mkdir -p "$(dirname "$dest")"
  case "$url" in
    https://*) ;;
    *) die "Refusing to download a non-HTTPS URL: $url" ;;
  esac
  if ! command -v curl >/dev/null 2>&1 && ! command -v wget >/dev/null 2>&1; then
    die "curl or wget is required to download Minecraft files."
  fi

  # curl/wget retry on their own, but some TLS/proxy drops still end a
  # transfer. Start the whole download again from a clean file a few times.
  while [ "$attempt" -le 3 ]; do
    rm -f "$dest"
    if command -v curl >/dev/null 2>&1; then
      if curl -fLsS --proto '=https' --proto-redir '=https' \
        --retry 4 --retry-delay 2 --retry-connrefused \
        --connect-timeout 30 --max-time 3600 -o "$dest" "$url"; then
        return 0
      fi
    elif wget -q -t 4 -T 30 ${WGET_HTTPS_ONLY:-} -O "$dest" "$url"; then
      return 0
    fi
    if [ "$attempt" -lt 3 ]; then
      warn "Download failed (attempt ${attempt}/3): $url; retrying."
      sleep $((attempt * 2)) || true
    fi
    attempt=$((attempt + 1))
  done
  die "Could not download $url after 3 attempts."
}

sha1_of() {
  local file="$1"
  if command -v sha1sum >/dev/null 2>&1; then
    sha1sum "$file" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 1 "$file" | awk '{print $1}'
  elif command -v openssl >/dev/null 2>&1; then
    openssl dgst -sha1 "$file" | sed 's/.*= //'
  else
    return 1
  fi
}

verify_sha1() {
  local file="$1" expected="$2" actual
  [ -n "$expected" ] || return 0
  [ -f "$file" ] || die "Missing downloaded file: $file"
  actual="$(sha1_of "$file")" || {
    warn "No sha1 tool found; not checking $file."
    return 0
  }
  [ "$actual" = "$expected" ] ||
    die "Checksum mismatch for $file (expected $expected, got $actual)."
}

download_jdk() {
  local machine arch url archive home major
  machine="$(uname -m)"
  case "$machine" in
    x86_64|amd64) arch="x64" ;;
    aarch64|arm64) arch="aarch64" ;;
    *) die "No portable JDK 25 for architecture ${machine}." ;;
  esac

  url="https://api.adoptium.net/v3/binary/latest/${JAVA_MAJOR}/ga/linux/${arch}/jdk/hotspot/normal/eclipse"
  archive="$TMP_ROOT/temurin-jdk.tar.gz"
  log "No usable Java ${JAVA_MAJOR} JDK found; downloading portable Eclipse Temurin JDK ${JAVA_MAJOR} for linux/${arch}."
  download_file "$url" "$archive"

  mkdir -p "$TMP_ROOT/jdk"
  tar -xzf "$archive" -C "$TMP_ROOT/jdk" ||
    die "Could not extract the portable JDK."
  home="$(find "$TMP_ROOT/jdk" -maxdepth 3 -type f -path '*/bin/java' -print -quit)"
  [ -n "$home" ] || die "The portable JDK archive does not contain bin/java."
  home="$(cd "$(dirname "$home")/.." && pwd -P)"
  major="$(java_major_of "$home/bin/java")" ||
    die "The downloaded JDK does not run."
  [ "$major" -ge "$JAVA_MAJOR" ] ||
    die "The downloaded JDK reports Java ${major}, not ${JAVA_MAJOR}."

  RESOLVED_JAVA_HOME="$home"
}

if try_existing_java; then
  log "Using Java $(java_major_of "$RESOLVED_JAVA_HOME/bin/java") at ${RESOLVED_JAVA_HOME}."
else
  download_jdk
  log "Using portable Java $(java_major_of "$RESOLVED_JAVA_HOME/bin/java") at ${RESOLVED_JAVA_HOME}."
fi

export JAVA_HOME="$RESOLVED_JAVA_HOME"
export PATH="$RESOLVED_JAVA_HOME/bin:$PATH"

# --- Mojang files ----------------------------------------------------------

MCM_DIR="$TMP_ROOT/minecraft"
mkdir -p "$MCM_DIR/versions/$MC_VERSION" "$MCM_DIR/libraries" "$MCM_DIR/assets/indexes" \
  "$MCM_DIR/assets/objects"

json_field() {
  local field="$1"
  sed -n "s/.*\"${field}\"[[:space:]]*:[[:space:]]*\"\\([^\"]*\\)\".*/\\1/p" | head -n 1
}

# Horizon's lock file names the 26.3 metadata it knows and the republishes it
# accepts. Mojang republishes the file when translations change; an even newer
# one is not accepted until Horizon updates, so the pinned official copy is used
# as the fallback.
LOCK_MANIFEST_SHA1="$(grep -oE '"manifest_sha1"[[:space:]]*:[[:space:]]*"[0-9a-f]{40}"' \
  "$HORIZON_ROOT/research-lock.json" | head -n 1 | sed -n 's/.*"\([0-9a-f]\{40\}\)"$/\1/p' || true)"
[ -n "$LOCK_MANIFEST_SHA1" ] ||
  die "research-lock.json does not pin Minecraft ${MC_VERSION} metadata."

VERSION_URL=""
VERSION_SHA1=""
log "Fetching Mojang's version manifest for Minecraft ${MC_VERSION}."
if download_file "$VERSION_MANIFEST_URL" "$TMP_ROOT/version_manifest_v2.json"; then
  MANIFEST="$TMP_ROOT/version_manifest_v2.json"
  VERSION_ENTRY="$(grep -oE "\"id\"[[:space:]]*:[[:space:]]*\"${MC_VERSION//./\\.}\"[^}]*" "$MANIFEST" | head -n 1 || true)"
  if [ -n "$VERSION_ENTRY" ]; then
    VERSION_URL="$(printf '%s' "$VERSION_ENTRY" | json_field url)"
    VERSION_SHA1="$(printf '%s' "$VERSION_ENTRY" | json_field sha1)"
  else
    warn "Minecraft ${MC_VERSION} is not in Mojang's version manifest; using the pinned metadata."
  fi
else
  warn "Could not fetch Mojang's version manifest; using the pinned metadata."
fi

if [ -z "$VERSION_SHA1" ] || ! grep -qF "\"$VERSION_SHA1\"" "$HORIZON_ROOT/research-lock.json"; then
  log "Mojang republished Minecraft ${MC_VERSION} metadata; using research-lock.json's pinned official copy."
  VERSION_SHA1="$LOCK_MANIFEST_SHA1"
  VERSION_URL="https://piston-meta.mojang.com/v1/packages/${VERSION_SHA1}/${MC_VERSION}.json"
fi

VERSION_JSON="$MCM_DIR/versions/$MC_VERSION/$MC_VERSION.json"
log "Downloading the Minecraft ${MC_VERSION} version metadata."
download_file "$VERSION_URL" "$VERSION_JSON"
verify_sha1 "$VERSION_JSON" "$VERSION_SHA1"

download_entry() {
  local entry="$1" url sha1 dest
  url="$(printf '%s' "$entry" | json_field url)"
  sha1="$(printf '%s' "$entry" | json_field sha1)"
  dest="$2"
  [ -n "$url" ] && [ -n "$dest" ] || die "Mojang's version metadata is incomplete."
  download_file "$url" "$dest"
  verify_sha1 "$dest" "$sha1"
}

CLIENT_ENTRY="$(grep -oE '"client"[[:space:]]*:[[:space:]]*\{[^}]*\}' "$VERSION_JSON" | head -n 1 || true)"
SERVER_ENTRY="$(grep -oE '"server"[[:space:]]*:[[:space:]]*\{[^}]*\}' "$VERSION_JSON" | head -n 1 || true)"
ASSET_ENTRY="$(grep -oE '"assetIndex"[[:space:]]*:[[:space:]]*\{[^}]*\}' "$VERSION_JSON" | head -n 1 || true)"
[ -n "$CLIENT_ENTRY" ] || die "Mojang's version metadata has no client jar."
[ -n "$SERVER_ENTRY" ] || die "Mojang's version metadata has no server jar."
[ -n "$ASSET_ENTRY" ] || die "Mojang's version metadata has no asset index."

log "Downloading client.jar and server.jar from Mojang."
download_entry "$CLIENT_ENTRY" "$MCM_DIR/versions/$MC_VERSION/$MC_VERSION.jar"
download_entry "$SERVER_ENTRY" "$MCM_DIR/server.jar"

ASSET_ID="$(printf '%s' "$ASSET_ENTRY" | json_field id)"
ASSET_SHA1="$(printf '%s' "$ASSET_ENTRY" | json_field sha1)"
ASSET_URL="$(printf '%s' "$ASSET_ENTRY" | json_field url)"
[ -n "$ASSET_ID" ] && [ -n "$ASSET_URL" ] || die "Mojang's asset index is incomplete."
ASSET_INDEX="$MCM_DIR/assets/indexes/$ASSET_ID.json"
log "Downloading Mojang's asset index ${ASSET_ID}."
download_file "$ASSET_URL" "$ASSET_INDEX"
verify_sha1 "$ASSET_INDEX" "$ASSET_SHA1"

# One downloader process per line. The helper keeps partial files out of place and
# checks the sha1, so a dropped connection cannot leave a valid-looking jar.
FETCH_HELPER="$TMP_ROOT/fetch-one.sh"
cat >"$FETCH_HELPER" <<'FETCH'
#!/usr/bin/env bash
set -euo pipefail
IFS=$'\t' read -r url dest sha1 <<< "${1:-}"
[ -n "$url" ] && [ -n "$dest" ] || { echo "bad download entry" >&2; exit 1; }
case "$url" in
  https://*) ;;
  *) echo "refusing to download a non-HTTPS URL: $url" >&2; exit 1 ;;
esac
mkdir -p "$(dirname "$dest")"
tmp="$dest.part.$$"
trap 'rm -f "$tmp"' EXIT
attempt=1
while :; do
  rm -f "$tmp"
  if command -v curl >/dev/null 2>&1; then
    if curl -fLsS --proto '=https' --proto-redir '=https' \
      --retry 4 --retry-delay 2 --retry-connrefused \
      --connect-timeout 30 --max-time 900 -o "$tmp" "$url"; then
      break
    fi
  elif wget -q -t 4 -T 30 ${WGET_HTTPS_ONLY:-} -O "$tmp" "$url"; then
    break
  fi
  if [ "$attempt" -ge 5 ]; then
    echo "download failed for $url after 5 attempts" >&2
    exit 1
  fi
  sleep $((attempt * 2)) || true
  attempt=$((attempt + 1))
done
if [ -n "$sha1" ]; then
  if command -v sha1sum >/dev/null 2>&1; then
    got="$(sha1sum "$tmp" | awk '{print $1}')"
  elif command -v shasum >/dev/null 2>&1; then
    got="$(shasum -a 1 "$tmp" | awk '{print $1}')"
  else
    got=""
  fi
  if [ -n "$got" ] && [ "$got" != "$sha1" ]; then
    echo "checksum mismatch for $url: expected $sha1, got $got" >&2
    exit 1
  fi
fi
mv "$tmp" "$dest"
trap - EXIT
FETCH

DOWNLOAD_JOBS="${HORIZON_DOWNLOAD_JOBS:-}"
if [ -z "$DOWNLOAD_JOBS" ]; then
  DOWNLOAD_JOBS="$(getconf _NPROCESSORS_ONLN 2>/dev/null || printf '4')"
  case "$DOWNLOAD_JOBS" in
    ''|*[!0-9]*) DOWNLOAD_JOBS=4 ;;
  esac
  [ "$DOWNLOAD_JOBS" -lt 4 ] && DOWNLOAD_JOBS=4
  [ "$DOWNLOAD_JOBS" -gt 16 ] && DOWNLOAD_JOBS=16
fi

download_entries() {
  local list="$1" count
  count="$(wc -l <"$list" | tr -d ' ')"
  if [ "$count" -eq 0 ]; then
    return 0
  fi
  if command -v xargs >/dev/null 2>&1 &&
    xargs --version 2>/dev/null | grep -q 'GNU'; then
    xargs -r -d '\n' -P "$DOWNLOAD_JOBS" -n 1 bash "$FETCH_HELPER" <"$list"
  else
    while IFS= read -r line; do
      bash "$FETCH_HELPER" "$line"
    done <"$list"
  fi
}

safe_relative() {
  case "$1" in
    ''|/*|*\\*) return 1 ;;
  esac
  case "/$1/" in
    *"/../"*) return 1 ;;
  esac
  return 0
}

LIBRARY_LIST="$TMP_ROOT/libraries.list"
: >"$LIBRARY_LIST"
grep -oE '"artifact"[[:space:]]*:[[:space:]]*\{[^}]*\}' "$VERSION_JSON" \
  >"$TMP_ROOT/artifacts.txt" || true
while IFS= read -r artifact; do
  path="$(printf '%s' "$artifact" | json_field path)"
  url="$(printf '%s' "$artifact" | json_field url)"
  sha1="$(printf '%s' "$artifact" | json_field sha1)"
  [ -n "$path" ] && [ -n "$url" ] || continue
  safe_relative "$path" || die "Unsafe library path in Mojang's metadata: $path"
  printf '%s\t%s\t%s\n' "$url" "$MCM_DIR/libraries/$path" "$sha1"
done <"$TMP_ROOT/artifacts.txt" >"$LIBRARY_LIST"

LIBRARY_COUNT="$(wc -l <"$LIBRARY_LIST" | tr -d ' ')"
[ "$LIBRARY_COUNT" -gt 0 ] || die "Mojang's version metadata has no library downloads."
log "Downloading ${LIBRARY_COUNT} Minecraft libraries from Mojang."
download_entries "$LIBRARY_LIST"
log "Minecraft libraries downloaded."

ASSET_LIST="$TMP_ROOT/assets.list"
: >"$ASSET_LIST"
grep -oE '"hash"[[:space:]]*:[[:space:]]*"[0-9a-f]{40}"' "$ASSET_INDEX" \
  >"$TMP_ROOT/asset-hashes.txt" || true
sed -n 's/.*"\([0-9a-f]\{40\}\)"$/\1/p' "$TMP_ROOT/asset-hashes.txt" | sort -u \
  >"$TMP_ROOT/asset-hashes-sorted.txt"
while IFS= read -r hash; do
  prefix="${hash:0:2}"
  printf '%s/%s/%s\t%s/assets/objects/%s/%s\t%s\n' \
    "$ASSET_OBJECT_URL" "$prefix" "$hash" \
    "$MCM_DIR" "$prefix" "$hash" "$hash"
done <"$TMP_ROOT/asset-hashes-sorted.txt" >"$ASSET_LIST"

ASSET_COUNT="$(wc -l <"$ASSET_LIST" | tr -d ' ')"
[ "$ASSET_COUNT" -gt 0 ] || die "Mojang's asset index has no objects."
log "Downloading ${ASSET_COUNT} Minecraft asset objects from Mojang."
log "This is the large step: the 26.3 assets are roughly 500 MB."
download_entries "$ASSET_LIST"
log "Minecraft asset objects downloaded."

# --- Prepare ---------------------------------------------------------------

log "Running horizon-prepare (it may compile Horizon's exporter sources when the archive has no precompiled bundle)."
"$HORIZON_ROOT/horizon-prepare" \
  --prepare \
  --root "$HORIZON_ROOT" \
  --minecraft-dir "$MCM_DIR" \
  --server-jar "$MCM_DIR/server.jar" \
  --java-home "$RESOLVED_JAVA_HOME" \
  --output resources \
  --complete

resources_complete "./resources" ||
  die "horizon-prepare finished but ./resources is still incomplete or stale."

log "Minecraft ${MC_VERSION} resources are ready in ./resources."
