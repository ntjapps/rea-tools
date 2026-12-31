#!/bin/bash
# The check expressions are single-quoted on purpose: `check` evaluates them.
# shellcheck disable=SC2016,SC2034,SC2329
# Checks what `rea mcp` asks Docker to run, with a fake `docker` on PATH (no container is started).
# Usage: bash tests/rea-mcp-test.sh
set -uo pipefail
REA="$(dirname "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")")/rea"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/samples/app" "$T/state"
chmod 755 "$T"
cat > "$T/bin/docker" <<'FAKE'
#!/bin/sh
[ "$1" = image ] && exit 0
printf '%s\n' "$@"
FAKE
chmod +x "$T/bin/docker"

FAILED=0
run() { OUT="$(cd "$T/samples" && PATH="$T/bin:$PATH" REA_STATE="$T/state" REA_USER=10001:10001 "$REA" "$@" 2>"$T/err")"; RC=$?; ERR="$(cat "$T/err")"; }
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; FAILED=1; fi; }
has() { grep -qxF -- "$1" <<<"$OUT"; }
last() { tail -n "$1" <<<"$OUT" | head -n 1; }
pair() { awk -v a="$1" -v b="$2" 'prev==a && $0==b {f=1} {prev=$0} END {exit !f}' <<<"$OUT"; }

run mcp "$T/samples/app"
check "server: starts" '[ $RC = 0 ]'
check "server: REA's --mcp is the only argument after the image" '[ "$(last 1)" = --mcp ] && [[ "$(last 2)" == local/rea:* ]]'
check "server: no network" 'pair --network none'
check "server: stdin kept open, no tty" 'has -i && ! has -it'
check "server: sample mounted read-only at the same path" 'pair -v "$T/samples/app:$T/samples/app:ro"'
check "server: capped and unprivileged" 'grep -q "^--memory=" <<<"$OUT" && has --cap-drop && pair --user 10001:10001'
check "server: the path is not passed to REA" '! has "$T/samples/app"'

run mcp
check "no sample: starts with no sample mount" '[ $RC = 0 ] && [ "$(last 1)" = --mcp ] && ! grep -q ":ro$" <<<"$OUT"'

run mcp ./app
check "relative ./ path is made absolute and mounted" 'pair -v "$T/samples/app:$T/samples/app:ro"'

REA_NETWORK=1 run mcp
check "REA_NETWORK=1 does not give the server a network" 'pair --network none'
run --online mcp
check "--online does not give the server a network" 'pair --network none'

REA_MCP_TOOL_FAMILIES=artifact run mcp
check "REA_* settings reach the server" 'pair -e REA_MCP_TOOL_FAMILIES'

run mcp "$T/samples/missing"
check "refuses a path that does not exist" '[ $RC = 2 ] && [ -z "$OUT" ] && grep -q "only existing sample paths" <<<"$ERR"'
run mcp app
check "refuses a bare relative word" '[ $RC = 2 ] && [ -z "$OUT" ]'
run mcp /
check "refuses to mount /" '[ $RC = 2 ] && [ -z "$OUT" ] && grep -q "whole tree" <<<"$ERR"'
run mcp /tmp
check "refuses to mount /tmp" '[ $RC = 2 ] && [ -z "$OUT" ]'

run mcp doctor
check "'mcp doctor' stays REA's own command" '[ "$(last 2)" = mcp ] && [ "$(last 1)" = doctor ] && ! has --mcp'
run mcp --help
check "'mcp --help' stays REA's own command" '[ "$(last 2)" = mcp ] && ! has --mcp'
run inspect "$T/samples/app"
check "other commands are unchanged" 'has inspect && has "$T/samples/app" && ! has --mcp'

[ $FAILED = 0 ] && echo "all checks pass"
exit $FAILED
