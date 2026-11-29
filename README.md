# Kubek blueprint: Horizon (Minecraft 26.3 in Rust)

A [Kubek](https://github.com/Seeroy/kubek-minecraft-dashboard) server-type blueprint for
[Horizon](https://github.com/gerdaroot/Horizon-Offline-Launcher), the Rust Minecraft 26.3
server used with **Horizon-Offline-Launcher**.

The package is `dist/horizon.kbp` (a zip of the manifest, resolver, icon, license notices
and the resource-preparation script). Install it from Kubek's **Server Types** page.

## Quick start

1. Run **Actions → Build Horizon ARM64 and blueprint → Run workflow** once. It publishes
   the `nightly` release with `horizon.kbp` and the ARM64 server.
2. Download `horizon.kbp` from that release (or build it locally).
3. In Kubek: **Server Types → upload** `horizon.kbp`.
4. Create a server: keep **Horizon build = nightly** and set the world name. During install
   Kubek downloads Minecraft 26.3 from Mojang's official servers and prepares Horizon's
   resources in the server folder (see below).
5. Start it, open the console, and run `whitelist add <your name>` and `op <your name>`.

## What it does

- Downloads Horizon's headless server for the panel's CPU:
  - **x86_64**: `horizon-server-linux-x86_64.tar.gz` from the
    `gerdaroot/Horizon-Offline-Launcher` nightly release.
  - **ARM64**: `horizon-server-linux-aarch64.tar.gz` from this repository's `nightly`
    release. Upstream does not publish Linux ARM64 builds; the GitHub Actions workflow in
    `.github/workflows/build-arm64.yml` builds one from the same source on an ARM64 runner.
- Prepares Minecraft 26.3's game files at install time. `scripts/auto-prepare.sh` downloads
  the official client jar, server jar, libraries and asset objects directly from Mojang into
  a temporary folder, runs `horizon-prepare --complete`, and removes the temporary files.
  No Mojang files are stored in this repository or in the `.kbp`.
- Reuses Java 25 already installed on the host. Only when no usable Java 25 JDK is found does
  it download a portable Eclipse Temurin JDK 25 into `/tmp` for the preparation.
- Runs `horizon-server init` non-interactively (`--eula`, offline by default, your port and
  world) and starts `horizon-server run` in the foreground so Kubek keeps the console and
  process control.
- Stops with the console `stop` command, which saves the world cleanly.
- Detects the real Horizon/Vanilla log lines (`Done (3.280s)!`, `Stopping the server`).
- Shows `server.toml` on the config page, and enables the console, backups and files tabs.
- Queries the Minecraft Java status protocol, so the player count works.

## Game files: prepared automatically at install

Horizon ships **none of Mojang's files**, and neither does this blueprint. The server needs
a prepared Minecraft 26.3 folder (`horizon-resources.json`, `facts.json`, registries,
commands, fonts, textures; about 600 MB). Kubek prepares it during the install:

1. `scripts/auto-prepare.sh` checks `resources/horizon-resources.json` and the launcher's
   `/data/.local/horizon-client/26.3/horizon-resources.json`; if either prepared marker is
   already there, it exits immediately.
2. It looks for Java 25 on the host (`JAVA_HOME`, `java` on `PATH`, then common JDK folders).
   A JDK 25 already installed is reused. If none is available it downloads a portable
   Eclipse Temurin JDK 25 into a temporary folder under `/tmp`.
3. It fetches Mojang's version manifest and the official 26.3 version metadata, then the
   client jar, server jar, required libraries, asset index and asset objects. If Mojang has
   republished the 26.3 metadata more recently than Horizon's `research-lock.json` accepts,
   the pinned official copy from `research-lock.json` is used instead.
4. It runs
   `./horizon-prepare --prepare --minecraft-dir <temp> --server-jar <temp>/server.jar --java-home <jdk> --output resources --complete`.
5. The temporary folder, including any portable JDK, is removed on exit. The prepared
   `resources/` folder stays in the server folder.

Requirements: network access to Mojang and Adoptium during install, and room for roughly
1 GB of temporary downloads plus the prepared resources. Because `resources/` is inside
the server folder, Kubek backups include it. If you already have a prepared folder from
Horizon-Offline-Launcher at `/data/.local/horizon-client/26.3`, the install reuses it.

The ARM64 server asset comes from this repository's `nightly` release, so run the workflow
once before installing on ARM64.

## Create-form options

| Option | Default | Meaning |
| --- | --- | --- |
| Horizon build | nightly | Only the moving `nightly` build is offered. |
| World name | `world` | Passed to `horizon-server init --world`. |
| Whitelist only | on | Offline mode accepts any name, so keep this on for a public VPS. |
| Online mode | off | Off for Horizon-Offline-Launcher; on only for official Minecraft clients. |
| Custom server archive | empty | Override the download with your own Linux tarball. |

After the first start, add players from the console:

```text
whitelist add Alex
op Alex
```

In offline mode Horizon writes the offline UUIDs, which is what the offline launcher uses.

## Ports and networking

The blueprint declares TCP `25565` (`SERVER_PORT`). Open it in the host firewall and, if the
VPS has one, its provider firewall. Do **not** expose Horizon's own panel port (`8130`); the
blueprint leaves it bound to localhost.

## Building the `.kbp`

```sh
npm install
npm run typecheck
npm run package     # writes dist/horizon.kbp
```

The `.kbp` contains `blueprint.json`, `versions.ts`, `icon.png`, `LICENSE`, `NOTICE`,
`HORIZON-LICENSE` and `scripts/auto-prepare.sh`. `versions.ts` is typed against
`@kubekpanel/blueprint-sdk` 0.4.x and runs in Kubek's resolver loader. Kubek extracts the
package and copies the script with a `template` install step before running it.

## Build workflow

- A `blueprint` job runs `npm ci`, `npm run typecheck` and `npm run package`, then attaches
  `horizon.kbp` to the release.
- The `arm64` job runs on `ubuntu-22.04-arm`, weekly and on demand. Building on 22.04
  keeps the binary compatible with Ubuntu 22.04+ and Debian 12+ (newer runners would
  require a newer glibc).
- It checks out `gerdaroot/Horizon-Offline-Launcher` at `nightly`.
- It builds `horizon-client` with `--no-default-features` (the headless engine),
  `horizon-server` and `horizon-prepare`, as Horizon's server packaging does.
- It bundles the three binaries with `research-lock.json`, `LICENSE`, Horizon's exporter
  source tree and `crates/horizon-prepare` (which `horizon-prepare` hashes when it compiles
  the exporter bundle with Java 25).
- It publishes `horizon-server-linux-aarch64.tar.gz` to the `nightly` prerelease on
  branch pushes and the schedule.
- Pushing a `v*` tag publishes the same files as a stable, latest release named after the
  tag (for example `v1.1.0`).

The workflow needs a **public** repository, because GitHub's ARM64 hosted runners are free
for public repositories.

## Notes and limits

- **Do not run `horizon-server update`.** The bundled updater still points at the deleted
  `horizon-rust/horizon` repository. Stop the server and use **Change Core** with the same
  blueprint and `nightly` build; Kubek keeps `server.toml` and the worlds and reinstalls the
  binaries.
- The ARM64 build is rebuilt from the moving `nightly` source; upstream x86_64 builds and
  this ARM64 build can be a few commits apart.
- Prepared game files are tied to Minecraft 26.3 and to a resources schema. If Horizon
  changes the schema, prepare the files again with a matching `horizon-prepare`.
- The blueprint is Linux-only. Horizon has no Windows server build upstream.

## License

The blueprint code is MIT. The icon is Horizon's `packaging/icons/hicolor/256x256` asset from
the MIT-licensed Horizon repository. The `.kbp` includes `LICENSE`, `NOTICE` and
`HORIZON-LICENSE` so both notices travel with the package. Horizon itself is MIT-licensed;
Minecraft assets are not included.
