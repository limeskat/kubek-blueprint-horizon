# Kubek blueprint: Horizon (Minecraft 26.3 in Rust)

A [Kubek](https://github.com/Seeroy/kubek-minecraft-dashboard) server-type blueprint for
[Horizon](https://github.com/horizon-rust/horizon) ([playhorizon.dev](https://playhorizon.dev)),
the Rust Minecraft 26.3 server.

The package is `dist/horizon.kbp` (a zip of the manifest, resolver, icon, license notices
and the install scripts). Install it from Kubek's **Server Types** page.

## Quick start

1. The workflow runs every 6 hours (and on demand). It publishes the `nightly` release
   with `horizon.kbp`, the ARM64 server and `horizon-arm64-version.txt`; the ARM64 job
   rebuilds only when the official Nightly changed (or on a push, tag or manual run).
2. Download `horizon.kbp` from that release (or build it locally).
3. In Kubek: **Server Types → upload** `horizon.kbp`.
4. Create a server: pick a dated **Horizon build** (newest first) and set the world name.
   During install Kubek downloads Horizon from the official project (or this repository on
   ARM64), then downloads Minecraft 26.3 from Mojang's official servers and prepares
   Horizon's resources in the server folder (see below).
5. Start it, open the console, and run `whitelist add <your name>` and `op <your name>`.

## What it does

- Downloads Horizon's headless server for the panel's CPU:
  - **x86_64**: the official dated Nightly build (`horizon-server-linux-x86_64.tar.gz`)
    listed by [horizon-rust/horizon](https://github.com/horizon-rust/horizon)'s signed
    releases list, read at install time.
  - **ARM64**: `horizon-server-linux-aarch64.tar.gz` from this repository's `nightly`
    release, matching the official Nightly named in `horizon-arm64-version.txt`. Upstream
    publishes no Linux ARM64 build; the GitHub Actions workflow in
    `.github/workflows/build-arm64.yml` builds one from the official source on an ARM64
    runner.
- Installs it the way Horizon's own installer does: the files go to `releases/nightly/` and
  `current` is a relative symlink to that folder. The server starts as
  `./current/horizon-server run`.
- Prepares Minecraft 26.3's game files at install time. `scripts/auto-prepare.sh` downloads
  the official client jar, server jar, libraries and asset objects directly from Mojang into
  a temporary folder, runs `horizon-prepare --complete`, and removes the temporary files.
  No Mojang files are stored in this repository or in the `.kbp`.
- Reuses Java 25 already installed on the host (a runtime is enough when the server archive ships
  precompiled exporters). Only when no usable Java 25 is found does it download a portable
  Eclipse Temurin JDK 25 into `/tmp` for the preparation.
- Runs `horizon-server init` non-interactively (`--eula`, your online-mode, whitelist, port
  and world choices) and starts the server in the foreground so Kubek keeps the console and
  process control.
- Stops with the console `stop` command, which saves the world cleanly.
- Detects the real Horizon/Vanilla log lines (`Done (3.280s)!`, `Stopping the server`).
- Shows `server.toml` on the config page, and enables the console, backups and files tabs.
- Queries the Minecraft Java status protocol, so the player count works.

## Updating: Kubek's Server Core button

Kubek's **Server Core** settings page is the update button, on both CPUs:

1. Stop the server in Kubek.
2. Open **Settings → Server Core**, pick the newest dated Nightly build and apply it
   (**Change core** / **Download & apply**).
3. Start the server again.

Kubek reruns the install with the new archive and keeps `server.toml`, the worlds and the
prepared `resources` when they are still valid; resources from an older Horizon build are
re-prepared automatically. A server still on the moving `nightly` version only has to pick
the newest dated build once.

On x86_64 the official updater also still works from the server folder:
`./current/horizon-server update`, and `./current/horizon-server rollback` returns to the
previous release. On ARM64 there is no official asset for this CPU, so use Server Core, a
reinstall or a custom archive. No browser extension or companion app is needed.

## Game files: prepared automatically at install

Horizon ships **none of Mojang's files**, and neither does this blueprint. The server needs
a prepared Minecraft 26.3 folder (`horizon-resources.json`, `facts.json`, registries,
commands, fonts, textures; about 600 MB). Kubek prepares it during the install:

1. `scripts/auto-prepare.sh` asks the current `horizon-prepare --check` whether
   `resources/` is complete. The marker file alone is not trusted: a folder prepared by an
   older Horizon build is re-prepared instead of being reused.
2. Otherwise it looks for a reusable prepared folder and links it as `resources` instead of
   downloading anything again. Every candidate must also pass `--check`:
   - `HORIZON_SHARED_RESOURCES` when set (only that folder is checked),
   - `/data/.local/horizon-client/26.3`,
   - `${XDG_DATA_HOME:-~/.local/share}/horizon/game-files/horizon-client/26.3` (where
     Horizon's official installer keeps them),
   - `~/.local/share/horizon/game-files/horizon-client/26.3`.
3. It looks for Java 25 on the host (`JAVA_HOME`, `java` on `PATH`, then common JDK folders).
   A Java 25 already installed is reused (a runtime suffices with the bundled exporters).
   If none is available it downloads a portable Eclipse Temurin JDK 25 into a temporary
   folder under `/tmp`.
4. It fetches Mojang's version manifest and the official 26.3 version metadata, then the
   client jar, server jar, required libraries, asset index and asset objects (HTTPS only).
   If Mojang has republished the 26.3 metadata more recently than Horizon's
   `research-lock.json` accepts, the pinned official copy from `research-lock.json` is used
   instead.
5. It runs
   `./current/horizon-prepare --prepare --root <release> --minecraft-dir <temp> --server-jar <temp>/server.jar --java-home <jdk> --output resources --complete`.
6. It checks the result with `--check` again. The temporary folder, including any portable
   JDK, is removed on exit. The prepared `resources/` folder stays in the server folder (or
   is the link from step 2).

Requirements: network access to Mojang and Adoptium during install, and room for roughly
1 GB of temporary downloads plus the prepared resources. Because `resources/` is inside
the server folder, Kubek backups include it; if `resources` is a link to a shared folder,
keep that folder available while backups run.

The ARM64 server asset comes from this repository's `nightly` release, built
automatically every 6 hours from the matching official Nightly, so it is available once the
workflow has run at least once.

## Install `exec` steps

Besides the declarative `download`, `template`, `chmod` and `writeFile` steps, the blueprint
runs these three `exec` commands. Kubek's Change Core pipeline keeps existing files, so the
scripts are installed under version-qualified names (`scripts/install-server-<version>.sh`,
`scripts/auto-prepare-<version>.sh`); an update therefore runs the new scripts instead of
the old ones. The `.kbp` itself still contains `scripts/install-server.sh` and
`scripts/auto-prepare.sh`.

1. `chmod +x scripts/install-server-<version>.sh && bash scripts/install-server-<version>.sh horizon-server.tar.gz`
   - Unpacks the downloaded Horizon archive into `releases/nightly/`, makes `horizon-server`,
     `horizon-engine` and `horizon-prepare` executable, and points the relative `current`
     symlink at it. No network access.
2. `chmod +x scripts/auto-prepare-<version>.sh && bash scripts/auto-prepare-<version>.sh`
   - Reuses `resources/` only when the current `horizon-prepare --check` accepts it.
     Otherwise it looks for a validated prepared folder in the locations listed under
     **Game files**, or downloads Minecraft 26.3's official metadata, client/server jars,
     libraries and asset objects over HTTPS from Mojang into a temporary folder under
     `${TMPDIR:-/tmp}`. It uses a Java 25 runtime already on the host, or downloads portable
     Eclipse Temurin JDK 25 from Adoptium into that temporary folder. It runs
     `horizon-prepare --prepare --root <release> --minecraft-dir <temp> --server-jar <temp>/server.jar --java-home <java> --output resources --complete`,
     checks the result with `--check`, and removes the temporary folder on exit.
3. World initialization shell step (only when `server.toml` is missing)
   - Reads the world name written to `.horizon-world`, validates it, and runs
     `./current/horizon-server init --eula [--offline] [--whitelist|--no-whitelist] --port <port> --world <name> --yes`,
     then removes `.horizon-world`. It writes `server.toml`, `eula.txt` and the world folder.

Only `./resources`, `releases/`, `current`, `scripts/`, `server.toml`, `eula.txt` and the world
are written inside the server folder. The only temporary files outside it are the
`${TMPDIR:-/tmp}` preparation workspace above, removed when preparation ends. No telemetry or
hidden downloads are performed.

Where the server archive comes from: x86_64 downloads the official dated Nightly archive
from `dl.playhorizon.dev`; ARM64 downloads `horizon-server-linux-aarch64.tar.gz` from this
repository's `nightly` release, built by `.github/workflows/build-arm64.yml` from the same
official Horizon commit (upstream publishes no Linux ARM64 server asset).

## Create-form options

| Option | Default | Meaning |
| --- | --- | --- |
| Horizon build | newest dated Nightly | Dated official Nightly builds, newest first. On ARM64 this repository's matching build is offered. |
| World name | `world` | Passed to `horizon-server init --world`. |
| Whitelist only | on | Keep it on unless the server is on a private network. |
| Online mode | on | Horizon's official default: Minecraft accounts are checked. Turn it off to accept any name (offline launchers); keep the whitelist on then. |
| Custom server archive | empty | Override the download with your own Linux tarball. |

After the first start, add players from the console:

```text
whitelist add Alex
op Alex
```

In offline mode Horizon writes offline UUIDs, which offline launchers use.

## Ports and networking

The blueprint declares TCP `25565` (`SERVER_PORT`). Open it in the host firewall and, if the
VPS has one, its provider firewall. Do **not** expose Horizon's own panel port (`8130`); the
blueprint leaves it bound to localhost.

## Building the `.kbp`

```sh
npm install
npm test
npm run typecheck
npm run package     # writes dist/horizon.kbp
```

The `.kbp` contains `blueprint.json`, `versions.ts`, `icon.png`, `LICENSE`, `NOTICE`,
`HORIZON-LICENSE`, `HORIZON-LICENSES/GPL-3.0.txt`, `HORIZON-LICENSES/MIT.txt`,
`scripts/install-server.sh` and `scripts/auto-prepare.sh`. `versions.ts` is typed against
`@kubekpanel/blueprint-sdk` 0.4.x and runs in Kubek's resolver loader. Kubek extracts the
package and copies the scripts with `template` install steps before running them.

## Build workflow

- A fast `plan` job asks GitHub for the latest official Nightly
  (`horizon-rust/horizon`, tag `nightly`), reads its date, short commit and full commit, and
  compares it with the published `horizon-arm64-version.txt`. On the 6-hour schedule it
  skips the build when they match; pushes, tags, manual runs and a new upstream Nightly
  always build.
- A `blueprint` job runs `npm ci`, `npm test`, `npm run typecheck` and `npm run package`,
  then attaches `horizon.kbp` to the release.
- The `arm64` job runs on `ubuntu-22.04-arm` when the plan asks for it. Building on 22.04
  keeps the binary compatible with Ubuntu 22.04+ and Debian 12+ (newer runners would
  require a newer glibc).
- It checks out the official [horizon-rust/horizon](https://github.com/horizon-rust/horizon)
  at the planned commit and verifies it.
- It installs the Rust version from Horizon's `tools/ci/rust-version`.
- It builds the headless engine (`horizon-game`, `--no-default-features`, binary
  `horizon-client`), `horizon-server` and `horizon-prepare`, as Horizon's own packaging
  does. It links with `lld`, because GNU ld has no range-extension thunks for AArch64
  and fails once the engine's text exceeds the 128 MiB reach of `R_AARCH64_CALL26` calls
  into mimalloc.
- It bundles the three binaries with `research-lock.json`, `LICENSE`, `LICENSES/`, `tools/`,
  Horizon's exporter test sources, `crates/horizon-prepare`, the shared `exporters/` bundle
  and `horizon-wasm-std.wasm` taken from the matching official x86_64 archive.
- It publishes `horizon-server-linux-aarch64.tar.gz` and `horizon-arm64-version.txt` to the
  `nightly` prerelease. The version file is what the resolver reads for ARM64 updates.
- Pushing a `v*` tag publishes the same files as a stable, latest release named after the
  tag (for example `v1.4.0`).
- The workflow runs every 6 hours (`0 */6 * * *`), on branch pushes touching the listed
  files, on `v*` tags, and on demand.

The workflow needs a **public** repository, because GitHub's ARM64 hosted runners are free
for public repositories.

## Notes and limits

- The x86_64 download is the official dated Nightly build; the ARM64 build is rebuilt from
  the same official Nightly commit, so the two stay in step unless the ARM64 marker is
  stale.
- Prepared game files are tied to Minecraft 26.3 and to a resources schema. If Horizon
  changes the schema, prepare the files again with a matching `horizon-prepare`.
- The blueprint is Linux-only. Horizon has no Windows server build upstream.

## License

The blueprint code is MIT. The icon is Horizon's `packaging/icons/hicolor/256x256` asset
from the Horizon project. The `.kbp` includes `LICENSE`, `NOTICE`, `HORIZON-LICENSE` and
the upstream license texts under `HORIZON-LICENSES/` so all notices travel with the
package. Horizon is licensed LGPL-3.0-or-later; code from before the license change was
also MIT. Minecraft assets are not included.
