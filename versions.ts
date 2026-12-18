import type {
  DownloadSpec,
  VersionEntry,
  VersionResolver,
  VersionResolverContext,
} from "@kubekpanel/blueprint-sdk";

const OFFICIAL_RELEASES_URL = "https://dl.playhorizon.dev/dist/releases.json";
const OFFICIAL_DL_BASE = "https://dl.playhorizon.dev";
const GITHUB_NIGHTLY =
  "https://github.com/horizon-rust/horizon/releases/download/nightly/horizon-server-linux-x86_64.tar.gz";
const ARM_RELEASES =
  "https://github.com/limeskat/kubek-blueprint-horizon/releases/download";
const ARM_VERSION_URL = `${ARM_RELEASES}/nightly/horizon-arm64-version.txt`;

const SERVER_ASSET = "horizon-server-linux-x86_64.tar.gz";
const NIGHTLY_ID = /^nightly-\d{4}-\d{2}-\d{2}-[0-9a-f]{7,40}$/;
const MAX_VERSIONS = 5;
const FETCH_TIMEOUT_MS = 8000;

interface ReleaseFile {
  name?: string;
}

interface ReleaseTag {
  tag?: string;
  files?: ReleaseFile[];
}

interface ReleasesPayload {
  bases?: string[];
  tags?: ReleaseTag[];
}

interface OfficialList {
  bases: string[];
  tags: string[];
}

// A dated tag is `nightly-YYYY-MM-DD-shortsha`.
function dateOf(tag: string): string {
  return tag.slice(8, 18);
}

async function fetchOk(
  ctx: VersionResolverContext,
  url: string,
): Promise<Response> {
  const res = await ctx.fetch(url, {
    headers: { "User-Agent": "kubek-blueprint-horizon" },
    signal: AbortSignal.timeout(FETCH_TIMEOUT_MS),
  });
  if (!res.ok) throw new Error(`${url}: HTTP ${res.status}`);
  return res;
}

// Horizon's releases list is a signed envelope: the payload is base64 JSON.
// Kubek runs the resolver in Bun, but Node also has atob and TextDecoder, so
// no Buffer is needed.
function decodePayload(payload: string): ReleasesPayload {
  const binary = atob(payload);
  const bytes = Uint8Array.from(binary, (char) => char.charCodeAt(0));
  return JSON.parse(new TextDecoder().decode(bytes)) as ReleasesPayload;
}

async function officialList(ctx: VersionResolverContext): Promise<OfficialList> {
  const res = await fetchOk(ctx, OFFICIAL_RELEASES_URL);
  const envelope = (await res.json()) as { payload?: unknown };
  if (typeof envelope.payload !== "string") return { bases: [], tags: [] };

  const payload = decodePayload(envelope.payload);
  const bases = (payload.bases ?? []).filter(
    (base): base is string => typeof base === "string",
  );
  const dated = (payload.tags ?? [])
    .filter(
      (entry): entry is ReleaseTag & { tag: string } =>
        typeof entry.tag === "string" &&
        NIGHTLY_ID.test(entry.tag) &&
        (entry.files ?? []).some((file) => file.name === SERVER_ASSET),
    )
    .map((entry, index) => ({ tag: entry.tag, index }));

  // Newest first; for one date keep the source order, then drop repeats.
  dated.sort((a, b) =>
    dateOf(a.tag) === dateOf(b.tag)
      ? a.index - b.index
      : dateOf(a.tag) < dateOf(b.tag)
        ? 1
        : -1,
  );
  const seen = new Set<string>();
  const tags: string[] = [];
  for (const entry of dated) {
    if (seen.has(entry.tag)) continue;
    seen.add(entry.tag);
    tags.push(entry.tag);
  }
  return { bases, tags };
}

function officialDownloadUrl(bases: string[], tag: string, file: string): string {
  const encodedTag = encodeURIComponent(tag);
  const encodedFile = encodeURIComponent(file);
  for (const base of bases) {
    if (!base.includes("{tag}") || !base.includes("{file}")) continue;
    const url = base
      .split("{tag}")
      .join(encodedTag)
      .split("{file}")
      .join(encodedFile);
    if (url.startsWith("https://")) return url;
  }
  return `${OFFICIAL_DL_BASE}/${encodedTag}/${encodedFile}`;
}

async function armVersion(ctx: VersionResolverContext): Promise<string | null> {
  try {
    const res = await fetchOk(ctx, ARM_VERSION_URL);
    const first = (await res.text()).trim().split(/\s+/)[0] ?? "";
    return NIGHTLY_ID.test(first) ? first : null;
  } catch {
    return null;
  }
}

const resolver: VersionResolver = {
  async listVersions(ctx): Promise<VersionEntry[]> {
    if (ctx.platform.os !== "linux") return [];

    if (ctx.platform.arch === "arm64") {
      const version = await armVersion(ctx);
      return [
        version
          ? { id: version, label: `Nightly ${dateOf(version)} (ARM64)` }
          : { id: "nightly", label: "Nightly (ARM64 build)" },
      ];
    }

    if (ctx.platform.arch !== "x64") return [];

    try {
      const { tags } = await officialList(ctx);
      if (tags.length > 0) {
        return tags.slice(0, MAX_VERSIONS).map((tag, index) => ({
          id: tag,
          label:
            index === 0
              ? `Nightly ${dateOf(tag)} · latest`
              : `Nightly ${dateOf(tag)}`,
        }));
      }
    } catch {
      // Fall back to the moving official Nightly below.
    }
    return [{ id: "nightly", label: "Nightly (latest official)" }];
  },

  async resolveDownload(version, ctx): Promise<DownloadSpec> {
    const custom = String(ctx.variables.ARCHIVE_URL ?? "").trim();
    if (custom) {
      return { url: custom, filename: "horizon-server.tar.gz" };
    }

    if (ctx.platform.os !== "linux") {
      throw new Error(`Horizon has no ${ctx.platform.os} server build`);
    }

    if (ctx.platform.arch === "arm64") {
      if (version !== "nightly" && !NIGHTLY_ID.test(version)) {
        throw new Error(`Unknown Horizon version: ${version}`);
      }
      return {
        url: `${ARM_RELEASES}/nightly/horizon-server-linux-aarch64.tar.gz`,
        filename: "horizon-server-linux-aarch64.tar.gz",
      };
    }

    if (ctx.platform.arch !== "x64") {
      throw new Error(`Horizon has no Linux build for ${ctx.platform.arch}`);
    }

    if (version === "nightly") {
      return { url: GITHUB_NIGHTLY, filename: SERVER_ASSET };
    }
    if (!NIGHTLY_ID.test(version)) {
      throw new Error(`Unknown Horizon version: ${version}`);
    }

    let bases: string[] = [];
    try {
      const list = await officialList(ctx);
      if (list.tags.includes(version)) bases = list.bases;
    } catch {
      // The direct distribution URL below still works for a known tag.
    }
    return {
      url: officialDownloadUrl(bases, version, SERVER_ASSET),
      filename: SERVER_ASSET,
    };
  },
};

export default resolver;
