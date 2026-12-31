# rea-tools

[REA (Reverse Engineer Anything)](https://github.com/ntjapps/rea) for Claude Code on hosts without Node, loaded
**on demand only**: a Claude Code skill (its one-line description is all a session carries until a reverse-engineering
task needs it) plus a `rea` CLI that runs in a memory-capped Docker container. The REA MCP server is deliberately not
registered; `rea mcp` starts it for those who [opt in](#mcp-server-opt-in).

| File | What it is |
|---|---|
| `Dockerfile` | Pinned images. `base`: Node 26 + `rea-agents` + procps (static JavaScript/Electron, .NET, Go, Rust, WASM, SQLite, packages). `native`: base + JDK 27 + Ghidra 12.2 + jadx-headless-mcp 0.9.0 (native binaries, Android APKs). Every download is checked against its SHA-256. |
| `patch-rea-jadx.mjs` | Run while building `native`: REA 7.2.0 only accepts jadx-headless-mcp 0.8.0, this makes it work with the pinned release. The build fails if REA changes the patched code or the bridge no longer compiles. |
| `rea` | The CLI wrapper (and `rea mcp`, the opt-in MCP server). Builds `local/rea:<version>` or `local/rea:<version>-native` on first use, picks the native image for `--provider ghidra` and Android/APK/JADX commands (or `REA_NATIVE=1`), runs it as a non-root uid with no capabilities and `--network none` (`REA_NETWORK=1` or a leading `--online` opts in), mounts only the sample paths you pass as arguments read-only at the same absolute path plus one writable output dir (`REA_OUT`, default `$REA_STATE/out`, mounted at `/out`), never `/home/GitProjects`, `/home` or `/tmp` as a whole, caps the container (`REA_MEMORY`, default 1500m base / 2g native; `REA_CPUS`, default 2), and passes REA's own `REA_*` settings (e.g. `REA_GHIDRA_DISABLED_ANALYZERS`) into the container. |
| `install-skill.sh` | Installs the `reverse-engineer-anything` skill from the `ntjapps/rea` fork at a pinned commit into `$CLAUDE_CONFIG_DIR/skills`, with this host's section (`claude/host-section.md`) inserted at the top. |
| `claude/host-section.md` | The host rules the skill follows: no MCP registration, use the `rea` CLI, memory checks, one heavy job at a time, no browser/Electron/process/device capture without an explicit instruction. |

## How it fits together

```
Claude Code session
  └─ skill "reverse-engineer-anything"  (~/.claude/skills; loaded only when a task needs it)
       └─ Bash: rea <command> ... --json
            └─ stack-config/rea  ->  rea-tools/rea  (wrapper)
                 └─ capped, non-root, no-network container: local/rea:<version>[-native], REA CLI inside
                      sees only the sample paths you pass (read-only, same absolute path) + /out (writable)
```

No Node, Ghidra or Java on the host, and no MCP server: Claude calls the REA CLI through Bash, one capped container per
command. REA's state (analysis snapshots, config) persists in `~/.local/share/rea-docker` (`REA_STATE`), mounted as the
container's home.

## Setup (Claude Code + REA in a container)

Prerequisites: Docker, `gh` logged in (the skill installer reads the `ntjapps/rea` fork through the GitHub API) and
`python3`.

1. **Clone and put `rea` on PATH.**

   ```bash
   git clone https://github.com/ntjapps/rea-tools.git /home/GitProjects/rea-tools
   command -v rea          # /home/GitProjects/stack-config/rea on hosts with stack-config on PATH
   ```

   `stack-config/rea` only forwards to `/home/GitProjects/rea-tools/rea`. On a host without stack-config, link the
   wrapper instead: `ln -s /home/GitProjects/rea-tools/rea ~/.local/bin/rea`.

2. **Install the skill** (pinned fork commit plus `claude/host-section.md`; an existing copy is backed up first):

   ```bash
   /home/GitProjects/rea-tools/install-skill.sh
   ```

3. **Get the images** (once per REA version). Check `free -m` first. The wrapper pulls
   `ghcr.io/ntjapps/rea-tools:<version>[-native]` when available and otherwise builds locally (about 1 min base, 2 min
   native):

   ```bash
   rea --version                 # base image: JavaScript/Electron, .NET, Go, Rust, WASM, SQLite, packages
   REA_NATIVE=1 rea --version    # native image: + JDK 27, Ghidra, JADX
   ```

   If the GHCR package is private, log Docker in first, otherwise the wrapper silently builds locally:
   `gh auth token | docker login ghcr.io -u <github-user> --password-stdin` (the token needs `read:packages`).

4. **Check REA inside the container:**

   ```bash
   REA_NATIVE=1 rea doctor --json
   ```

   Expected: `node`, `ghidra*` and `jadx` are `ok`. `hopper`, `ida-registration` and `skill:identity` report false by
   design (not installed; the skill lives in Claude Code, not in the container). Do not run `rea setup` to "fix" them.

5. **Optional: allow `rea` without prompts.** In `~/.claude/settings.json` add `"Bash(rea:*)"` to
   `permissions.allow`.

6. **Start a new Claude Code session.** Skills load at session start; `reverse-engineer-anything` should appear in the
   skill list.

## Use from Claude Code

Ask for the task in plain words; the skill loads on demand and Claude runs `rea` through Bash:

- "Reverse engineer `/home/GitProjects/x/app.asar` and explain how login works."
- "Decompile `main` in `/tmp/samples/tool` with Ghidra."
- "What changed between `/tmp/a.apk` and `/tmp/b.apk`?"

Or invoke it explicitly: `/reverse-engineer-anything <task>`.

Rules the skill follows on this host (from `claude/host-section.md`):

- **Paths:** pass each target as its own absolute path argument; only those paths are mounted (read-only) and a path that is
  `/home/GitProjects`, `/home`, `/tmp` or contains them is refused: copy the sample into its own directory first (readable by
  the container uid, `10001` when you are root). Results go to the output dir (`REA_OUT`).
- **No network by default:** the container has none; `REA_NETWORK=1` (or `rea --online ...`) only when a command must download
  something or capture traffic and you asked for it.
- **One heavy job at a time:** memory is checked before each run; Ghidra/JADX runs are treated like a test suite.
- **No live capture without an explicit instruction:** browser/Electron/native-UI/process capture, adb device actions
  and network capture run only when you ask for them in that message.
- **No MCP registration:** missing REA MCP tools are expected; Claude uses the CLI.

## Use directly

```bash
rea analyze-javascript-application /absolute/path/to/app --json
rea inspect /absolute/path/to/binary --provider ghidra --json
rea inspect-go-binary /absolute/path/to/go-binary --json
rea --help                       # all commands; rea <command> --help for flags
```

Check `grep MemAvailable /proc/meminfo` first (at least 1 GB, about 2.2 GB for Ghidra) and run one REA job at a time.

Ghidra on a large binary (measured: an 11.8 MB Rust binary) runs out of the 2g native cap during auto-analysis, mostly in
the decompiler worker processes, and is OOM-killed inside the container (`Ghidra exited before bridge startup`,
`SIGKILL`). Disable switch analysis instead of raising the cap; with this it completed at 2g in about 5 minutes, close to
REA's 330 s startup limit:

```bash
REA_GHIDRA_DISABLED_ANALYZERS="Decompiler Switch Analysis" rea inspect /abs/path/big-binary --provider ghidra --json
```

Small binaries need nothing extra (a 97 KB ELF: about 40 s). Every `REA_*` variable other than the wrapper's own
(`REA_MEMORY`, `REA_CPUS`, `REA_NATIVE`, `REA_REBUILD`, `REA_STATE`, `REA_TOOLS_DIR`) is passed into the container.

## MCP server (opt-in)

For debugging an analysis interactively (one open target across several calls), `rea mcp` starts REA's own MCP server
over stdio in the same capped container. Nothing registers it: there is no `.mcp.json` here, the skill keeps using the
CLI, and you add it yourself when you want it and remove it afterwards.

```bash
rea --version                                            # build or pull the image first, or the client times out
claude mcp add rea -- rea mcp /abs/path/to/sample-dir    # one or more existing paths, or none
claude mcp remove rea
```

- **Mounts and network:** the listed paths are mounted read-only at the same path for the life of the server, with the
  same refusals as the CLI. It never gets a network (`--online` and `REA_NETWORK` are ignored), so browser, Electron,
  device and download tools cannot reach anything. The only writable places are `/out` (`REA_OUT`) and REA's state
  directory (`REA_STATE`).
- **Not read-only:** this is REA's catalogue as it is (288 tools in REA 7.2.0). Most are not marked `readOnlyHint`, and
  some annotate functions, write exports or run debugger and tool commands inside the container. The container is the
  boundary; review calls before allowing them.
- **Narrowing the tool list:** set `REA_MCP_TOOL_FAMILIES`, for example
  `claude mcp add rea -e REA_MCP_TOOL_FAMILIES=session,artifact,application -- rea mcp /abs/path`. REA reports the
  valid family names when one is wrong. Other `REA_*` settings reach the server the same way.
- **Cost:** the container stays up, under its memory cap, as long as the client session does. Do not run a second REA
  job beside it. Ghidra or Android work needs `-e REA_NATIVE=1`.
- **Answering "is it working":** `rea doctor --json` (CLI) checks the providers inside the container; `rea mcp doctor`
  is REA's own startup and tool-listing command and is passed through unchanged, as are `rea mcp add` and `rea mcp --help`.

`bash tests/rea-mcp-test.sh` checks what `rea mcp` asks Docker to run (fake `docker`, no container).

## GitHub workflows (manual only)

Both run only from the Actions tab (`workflow_dispatch`); there are no push, tag or schedule triggers, and builds use
plain buildx (no Blacksmith).

- **Build REA images** (`build-images.yaml`): builds `base`, `native` or both and, on `main` with *publish* ticked,
  pushes `ghcr.io/ntjapps/rea-tools:<version>` and `:<version>-native`. The `rea` wrapper pulls these when the local
  image is missing and builds locally otherwise.
- **Check scripts** (`check.yaml`): `bash -n` and shellcheck on `rea` and `install-skill.sh`.

Branches: `main` (default) and `dev`; work goes into `dev`, `main` is promoted from it.

## Releases and tags

- No release tags: `main` is the release. Work branches off `dev`, PRs go into `dev`, and `dev` -> `main` happens only by promotion when the owner says so. Do not create `v*` tags here.
- The image version comes from `REA_VERSION` in the `Dockerfile`, not from a git tag. The owner publishes `ghcr.io/ntjapps/rea-tools` by dispatching `build-images.yaml` on `main` and installs with the Setup and Update steps below; deploys are never run by CI.

## Update

- REA: bump `REA_VERSION` in the `Dockerfile`, then `REA_REBUILD=1 rea --version` (and `REA_NATIVE=1 REA_REBUILD=1 rea --version`).
- Ghidra or JADX: change the URL and SHA-256 ARGs together, then rebuild the native image.
- Skill: `./install-skill.sh <fork commit>`, then start a new Claude Code session. Re-run it after
  `claude/host-section.md` changes too.

## Remove

```bash
rm -rf ~/.claude/skills/reverse-engineer-anything ~/.claude/skills/reverse-engineer-anything.bak-*
docker rmi local/rea:<version> local/rea:<version>-native
rm -rf ~/.local/share/rea-docker      # REA state
```
