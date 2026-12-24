// Makes the installed rea-agents work with the jadx-headless-mcp release pinned in the Dockerfile.
//
//   node patch-rea-jadx.mjs <rea-agents dir> <version> <jar sha256> <jar url> <source revision>
//
// REA 7.2.0 supports exactly one jadx-headless-mcp release (0.8.0): it refuses any other version, and its Java bridge does not
// compile against 0.8.1+ (the MCP Kotlin SDK dropped the two-argument StdioServerTransport constructor). REA only uses the jar's
// classes, not the jar's own MCP tools, so tool renames in jadx-headless-mcp do not matter here.
// Fails when a spot to patch is not found, so an REA bump that changes this code stops the build. Drop this file once REA
// supports the pinned release itself.
import { readFileSync, readdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";

const [root, version, sha256, url, revision] = process.argv.slice(2);
if (!revision) throw new Error("usage: patch-rea-jadx.mjs <dir> <version> <sha256> <url> <revision>");

// The release record is bundled into several dist files: replace it in each of them.
const record =
  /version:\s*"[\d.]+",(\s*)revision:\s*"[0-9a-f]{40}",\s*sha256:\s*"[0-9a-f]{64}",\s*url:\s*"https:\/\/github\.com\/1013503897\/jadx-headless-mcp\/[^"]+"/gu;
let patched = 0;
for (const entry of readdirSync(join(root, "dist"), { recursive: true, withFileTypes: true })) {
  if (!entry.isFile() || !entry.name.endsWith(".js")) continue;
  const file = join(entry.parentPath, entry.name);
  const source = readFileSync(file, "utf8");
  const result = source.replace(
    record,
    (_, gap) =>
      `version: "${version}",${gap}revision: "${revision}",${gap}sha256: "${sha256}",${gap}url: "${url}"`,
  );
  if (result === source) continue;
  writeFileSync(file, result);
  patched += 1;
}
if (patched === 0) throw new Error("REA's jadx release record was not found");

const bridge = join(root, "bridge/android/ReaJadxBridge.java");
const before = "CoreKt.buffered(JvmCoreKt.asSink(protocolOut)));";
const source = readFileSync(bridge, "utf8");
if (source.split(before).length !== 2) throw new Error("REA's StdioServerTransport call was not found exactly once");
writeFileSync(
  bridge,
  source.replace(before, "CoreKt.buffered(JvmCoreKt.asSink(protocolOut)),\n        builder -> Unit.INSTANCE);"),
);
console.log(`patched ${patched} dist files and the bridge for jadx-headless-mcp ${version}`);
