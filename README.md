# Kubek blueprint: Horizon (Minecraft 26.3 in Rust)

A [Kubek](https://github.com/Seeroy/kubek-minecraft-dashboard) server-type blueprint for
[Horizon](https://github.com/gerdaroot/Horizon-Offline-Launcher), the Rust Minecraft 26.3
server used with **Horizon-Offline-Launcher**.

The package is `dist/horizon.kbp` (a zip of the manifest, resolver, icon and license
notices). Install it from Kubek's **Server Types** page.

## Quick start

1. Run **Actions → Build Horizon ARM64 and blueprint → Run workflow** once. It publishes
   the `nightly` release with `horizon.kbp` and the ARM64 server.
2. Download `horizon.kbp` from that release (or build it locally).
3. In Kubek: **Server Types → upload** `horizon.kbp`.
4. Create a server: keep **Horizon build = nightly**, set the world name, and point
   **Prepared game files** at your prepared 26.3 folder, or leave the default archive and
   upload the files into `resources/` after creation (see below).
5. Start it, open the console, and run `whitelist add <your name>` and `op <your name>`.

## What it does

- Downloads Horizon's headless server for the panel's CPU:
  - **x86_64**: `horizon-server-linux-x86_64.tar.gz` from the
    `gerdaroot/Horizon-Offline-Launcher` nightly release.
  - **ARM64**: `horizon-server-linux-aarch64.tar.gz` from this repository's `nightly`
    release. Upstream does not publish Linux ARM64 builds; the GitHub Actions workflow in
    `.github/workflows/build-arm64.yml` builds one from the same source on an ARM64 runner.
- Runs `horizon-server init` non-interactively (`--eula`, offline by default, your port and
  world) and starts `horizon-server run` in the foreground so Kubek keeps the console and
  process control.
- Stops with the console `stop` command, which saves the world cleanly.
- Detects the real Horizon/Vanilla log lines (`Done (3.280s)!`, `Stopping the server`).
- Shows `server.toml` on the config page, and enables the console, backups and files tabs.
- Queries the Minecraft Java status protocol, so the player count works.

## Before you install: prepared game files

Horizon ships **none of Mojang's files**. The server refuses to boot without a prepared
Minecraft 26.3 folder (`horizon-resources.json`, `facts.json`, registries, commands, fonts,
textures; about 600 MB). Prepare it on a computer with Minecraft 26.3 and Java 25:

```sh
horizon-prepare --prepare --server-jar /path/to/26.3-server.jar
```

or use the Prepare button in Horizon-Offline-Launcher. Then give the Kubek host the folder
in one of these ways:

1. **`RESOURCES_PATH`** (best when Kubek runs on the host): copy the prepared `26.3` folder
   to a path the panel can see, for example `/srv/horizon/26.3`, and enter that absolute path
   in the create form. If Kubek runs in Docker, the path must be inside the container or a
   mounted volume. The blueprint symlinks it as `resources/` in the server folder.
2. **`RESOURCES_URL`** (best for a Dockerized panel): host a tarball and enter its URL. The
   archive may contain the **contents** of `26.3` at its root:
   ```sh
   tar -czf horizon-26.3.tar.gz -C /path/to/26.3 .
   ```
   Or it may contain a single top-level folder (for example `26.3/`); that folder is
   stripped automatically. The blueprint moves it to a per-server
   `.horizon-resources/<server-id>` folder next to the server folders and symlinks it as
   `resources/`, so Kubek backups skip it (symlinks are not followed).
3. **Manual upload** (fallback): leave the default archive, create the server, then upload
   the prepared files into its `resources/` folder with Kubek's file manager. The default
   empty archive leaves `resources/` as a real, empty directory for this. These files are
   inside the server folder and **are included in backups**; use option 1 or 2 for a large
   server.

Options 1 and 2 keep the ~600 MB of game files outside the server folder, so backups stay
small. The default `RESOURCES_URL` is a 45-byte empty tarball in this repository, so it works
without a release. The ARM64 server asset still comes from the `nightly` release, so run the
workflow once before installing on ARM64.

## Create-form options

| Option | Default | Meaning |
| --- | --- | --- |
| Horizon build | nightly | Only the moving `nightly` build is offered. |
| World name | `world` | Passed to `horizon-server init --world`. |
| Whitelist only | on | Offline mode accepts any name, so keep this on for a public VPS. |
| Online mode | off | Off for Horizon-Offline-Launcher; on only for official Minecraft clients. |
| Prepared game files path | empty | Absolute path visible to the panel to the prepared `26.3` folder. |
| Prepared game files archive | small empty archive | Optional tarball URL with the prepared files. |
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

The `.kbp` contains `blueprint.json`, `versions.ts`, `icon.png`, `LICENSE`, `NOTICE` and
`HORIZON-LICENSE`. `versions.ts` is typed against `@kubekpanel/blueprint-sdk` 0.4.x and runs
in Kubek's resolver loader.

## Build workflow

- A `blueprint` job runs `npm ci`, `npm run typecheck` and `npm run package`, then attaches
  `horizon.kbp` to the release.
- The `arm64` job runs on `ubuntu-22.04-arm`, weekly and on demand. Building on 22.04
  keeps the binary compatible with Ubuntu 22.04+ and Debian 12+ (newer runners would
  require a newer glibc).
- It checks out `gerdaroot/Horizon-Offline-Launcher` at `nightly`.
- It builds `horizon-client` with `--no-default-features` (the headless engine) and
  `horizon-server`, exactly as Horizon's server Dockerfile does.
- It publishes `horizon-server-linux-aarch64.tar.gz` to the `nightly` prerelease.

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
