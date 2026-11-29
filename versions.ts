import type {
  DownloadSpec,
  VersionEntry,
  VersionResolver,
} from "@kubekpanel/blueprint-sdk";

const UPSTREAM_RELEASES =
  "https://github.com/gerdaroot/Horizon-Offline-Launcher/releases/download";
const ARM_RELEASES =
  "https://github.com/limeskat/kubek-blueprint-horizon/releases/download";

// Upstream publishes the headless Linux x86_64 archive on its release tags.
// There is no Linux ARM64 archive upstream, so this repo's GitHub Actions
// workflow builds one from the same source and publishes it under `nightly`.
const X64_VERSIONS = ["nightly", "v0.2.97.1", "v0.2.97"];

const resolver: VersionResolver = {
  async listVersions(ctx): Promise<VersionEntry[]> {
    if (ctx.platform.os !== "linux") return [];
    if (ctx.platform.arch === "arm64") {
      return [{ id: "nightly", label: "Nightly (ARM64 build)" }];
    }
    return X64_VERSIONS.map((id) => ({
      id,
      label: id === "nightly" ? "Nightly (latest)" : id,
    }));
  },

  async resolveDownload(version, ctx): Promise<DownloadSpec> {
    const custom = String(ctx.variables.ARCHIVE_URL ?? "").trim();
    if (custom) {
      return { url: custom, filename: "horizon-server.tar.gz" };
    }

    if (ctx.platform.arch === "arm64") {
      if (version !== "nightly") {
        throw new Error(
          `No ARM64 Horizon build for ${version}; choose the nightly build`,
        );
      }
      return {
        url: `${ARM_RELEASES}/nightly/horizon-server-linux-aarch64.tar.gz`,
        filename: "horizon-server-linux-aarch64.tar.gz",
      };
    }

    if (ctx.platform.arch !== "x64") {
      throw new Error(`Horizon has no Linux build for ${ctx.platform.arch}`);
    }
    if (!X64_VERSIONS.includes(version)) {
      throw new Error(`Unknown Horizon version: ${version}`);
    }
    return {
      url: `${UPSTREAM_RELEASES}/${version}/horizon-server-linux-x86_64.tar.gz`,
      filename: "horizon-server-linux-x86_64.tar.gz",
    };
  },
};

export default resolver;
