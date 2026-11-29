# Kubek blueprint: Horizon (Minecraft 26.3 in Rust)

A [Kubek](https://github.com/Seeroy/kubek-minecraft-dashboard) server-type blueprint for
[Horizon](https://github.com/gerdaroot/Horizon-Offline-Launcher), the Rust Minecraft 26.3
server used with **Horizon-Offline-Launcher**.

The package is `dist/horizon.kbp` (a zip of `blueprint.json`, `versions.ts`, `icon.png`).
Install it from Kubek's **Server Types** page.

## What it does

- Downloads Horizon's headless server for the panel's CPU:
  - **x86_64**: `horizon-server-linux-x86_64.tar.gz` from the
    `gerdaroot/Horizon-Offline-Launcher` release you pick.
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
in one of three ways:

1. **`RESOURCES_PATH`** (recommended for a VPS): copy the prepared `26.3` folder to the host,
   for example `/srv/horizon/26.3`, and enter that absolute path in the create form. The
   blueprint symlinks it as `resources/` in the server folder.
2. **`RESOURCES_URL`**: host a tarball and enter its URL. The archive must contain the
   **contents** of `26.3` at its root:
   ```sh
   tar -czf horizon-26.3.tar.gz -C /path/to/26.3 .
   ```
   A single top-level folder is also flattened automatically.
3. **Manual upload**: leave both empty (the default URL is an empty placeholder), create
   the server, then upload the files into its `resources/` folder with Kubek's file manager.

The default `RESOURCES_URL` points at `empty-resources.tar.gz` in this repository's
`nightly` release. On a fresh repository, run the ARM64 workflow once before installing the
blueprint, otherwise that placeholder asset does not exist yet.

## Create-form options

| Option | Default | Meaning |
| --- | --- | --- |
| Horizon build | nightly | x86_64 also offers `v0.2.97.1` and `v0.2.97`. ARM64 is nightly only. |
| World name | `world` | Passed to `horizon-server init --world`. |
| Whitelist only | on | Offline mode accepts any name, so keep this on for a public VPS. |
| Online mode | off | Off for Horizon-Offline-Launcher; on only for official Minecraft clients. |
| Prepared game files path | empty | Absolute host path to the prepared `26.3` folder. |
| Prepared game files archive | empty placeholder | Tarball with the prepared files. |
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

The `.kbp` contains only `blueprint.json`, `versions.ts` and `icon.png`. `versions.ts` is
typed against `@kubekpanel/blueprint-sdk` 0.5.x and runs in Kubek's resolver loader.

## ARM64 build workflow

- Runs on `ubuntu-24.04-arm`, weekly and on demand.
- Checks out `gerdaroot/Horizon-Offline-Launcher` at `nightly`.
- Builds `horizon-client` with `--no-default-features` (the headless engine) and
  `horizon-server`, exactly as Horizon's server Dockerfile does.
- Publishes `horizon-server-linux-aarch64.tar.gz` and `empty-resources.tar.gz` to the
  `nightly` prerelease.

The workflow needs a **public** repository, because GitHub's ARM64 hosted runners are free
for public repositories.

## Notes and limits

- **Do not run `horizon-server update`.** The bundled updater still points at the deleted
  `horizon-rust/horizon` repository. Update by creating the server again in Kubek with a
  newer build.
- The ARM64 build is rebuilt from the moving `nightly` source; upstream x86_64 builds and
  this ARM64 build can be a few commits apart.
- Prepared game files are tied to Minecraft 26.3 and to a resources schema. If Horizon
  changes the schema, prepare the files again with a matching `horizon-prepare`.
- The blueprint is Linux-only. Horizon has no Windows server build upstream.

## License

The blueprint code is MIT. The icon is Horizon's `packaging/icons/hicolor/256x256` asset from
the MIT-licensed Horizon repository. Horizon itself is MIT-licensed; Minecraft assets are
not included.
