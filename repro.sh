#!/usr/bin/env bash
# Reproduce: a failed forced reinstall removes the working install.
#
# Everything runs in a temporary directory with isolated mise state. The mise installation of whoever runs this script, and this repository, stay unchanged.
# [PASS] means the behavior described in README.md was observed.
# Exit status: 0 = problem reproduced, 1 = a check did not pass (for example because the problem is fixed), 2 = setup error.
# Set REPRO_KEEP_TMP=1 to keep the temporary directory and its logs.
set -u
set -o pipefail
exec </dev/null

repo_dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)

mise_bin=$(command -v mise || true)
if [ -z "$mise_bin" ]; then
    echo "error: mise is not on PATH" >&2
    exit 2
fi
# Prefer the system python3. Resolving python3 through a mise shim can require trusting this repository's mise.toml, which exists only for the reproduction.
if [ -x /usr/bin/python3 ]; then
    python_bin=/usr/bin/python3
else
    python_bin=$(command -v python3 || true)
fi
if [ -z "$python_bin" ]; then
    echo "error: python3 is required to serve the assets" >&2
    exit 2
fi

# Remove inherited mise and XDG settings, so they cannot redirect mise state or change what is checked. The setup below sets the values this script uses.
for var in $(compgen -e MISE_); do unset "$var"; done
unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME XDG_STATE_HOME GITHUB_TOKEN

tmp=$(mktemp -d "${TMPDIR:-/tmp}/mise-failed-reinstall-repro.XXXXXX") || exit 2
tmp=$(cd "$tmp" && pwd)
server_pid=""
# shellcheck disable=SC2329 # invoked via the EXIT trap below
cleanup() {
    if [ -n "$server_pid" ]; then
        kill "$server_pid" 2>/dev/null || true
        wait "$server_pid" 2>/dev/null || true
    fi
    if [ "${REPRO_KEEP_TMP:-}" = "1" ]; then
        echo "kept temporary directory: $tmp"
    else
        rm -rf "$tmp"
    fi
}
trap cleanup EXIT

failures=0
pass() { echo "[PASS] $1"; }
fail() { echo "[FAIL] $1"; failures=$((failures + 1)); }
step() { echo; echo "== $1"; }
show() { sed 's/^/    /' "$1"; }

# Serve assets/ on a free localhost port, as the publisher's download server. The port is chosen at runtime, so repro.sh passes the base URL to the plugin through the environment. It passes the artifact file's path the same way, because hooks cannot locate the copied plugin.
port=$("$python_bin" -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()')
"$python_bin" -m http.server "$port" --bind 127.0.0.1 \
    --directory "$repo_dir/assets" >"$tmp/server.log" 2>&1 &
server_pid=$!
export REPRO_ASSET_BASE_URL="http://127.0.0.1:$port"
ready=0
for _ in {1..50}; do
    if "$python_bin" -c 'import sys, urllib.request; urllib.request.urlopen(sys.argv[1], timeout=1)' \
        "$REPRO_ASSET_BASE_URL/repro-tool-1.tar.gz" 2>/dev/null; then
        ready=1
        break
    fi
    sleep 0.1
done
if [ "$ready" != "1" ]; then
    echo "error: asset server did not start" >&2
    show "$tmp/server.log" >&2
    exit 2
fi

echo "mise version: $("$mise_bin" --version 2>/dev/null)"
echo "asset server: $REPRO_ASSET_BASE_URL"

# Give mise fresh state under $tmp and copy the project there.
project="$tmp/project"
mkdir -p "$project" "$tmp/home" || exit 2
cp "$repo_dir/mise.toml" "$project/" || exit 2
cp -R "$repo_dir/plugin" "$project/" || exit 2
printf '1\n' >"$project/plugin/artifact.txt" || exit 2
export HOME="$tmp/home"
export MISE_DATA_DIR="$tmp/data"
export MISE_CACHE_DIR="$tmp/cache"
export MISE_CONFIG_DIR="$tmp/config"
export MISE_STATE_DIR="$tmp/state"
export MISE_TRUSTED_CONFIG_PATHS="$project"
export REPRO_ARTIFACT_FILE="$project/plugin/artifact.txt"
cd "$project" || exit 2

# Replace the artifact under version 1.0.0: switch the copy's artifact file to asset 2, and clear the mise cache. Clearing the cache stands in for the cache expiring after the upstream artifact changes.
replace_artifact() {
    printf '2\n' >plugin/artifact.txt || exit 2
    rm -rf "$MISE_CACHE_DIR"
    echo "    version 1.0.0 now serves asset 2; mise cache dropped"
}

tool_version() {
    "$mise_bin" exec -- repro-tool 2>/dev/null
}

asset1_sha256=d5bb0d01d6a13337c38fe83cee55797c5a95d38ea29fbde87a8dfa55fe159bae
asset2_sha256=15bc8498d23f22e6025b6ec31200cb88ffd2317380bb0b92295a188fddc23ade

step "Install version 1.0.0 while it serves asset 1"
if "$mise_bin" install >"$tmp/install1.log" 2>&1 \
    && [ "$(tool_version)" = "repro-tool 1" ]; then
    pass "installed repro-tool 1.0.0 and it runs (asset 1)"
else
    fail "initial install"
    show "$tmp/install1.log"
fi

step "The artifact under version 1.0.0 is replaced with asset 2"
replace_artifact

step "Forced reinstall of the same version fails the checksum check"
"$mise_bin" install --force repro-tool@1.0.0 >"$tmp/reinstall.log" 2>&1
reinstall_status=$?
grep -iE 'checksum|expected|actual' "$tmp/reinstall.log" | sed 's/^/    /' || show "$tmp/reinstall.log"
if [ "$reinstall_status" -ne 0 ] \
    && grep -qi 'checksum mismatch' "$tmp/reinstall.log" \
    && grep -q "Expected: $asset1_sha256" "$tmp/reinstall.log" \
    && grep -q "Actual:   $asset2_sha256" "$tmp/reinstall.log"; then
    pass "mise install --force repro-tool@1.0.0 downloads asset 2 and fails against the recorded asset 1 checksum"
else
    fail "forced reinstall did not fail with the expected checksum mismatch (exit $reinstall_status)"
fi

step "The previously working install is gone"
if [ "$(tool_version)" != "repro-tool 1" ] \
    && [ ! -e "$MISE_DATA_DIR/installs/repro-tool/1.0.0/bin/repro-tool" ]; then
    pass "repro-tool 1.0.0 no longer runs; no install of it remains"
else
    fail "the previous install survived the failed reinstall"
    "$mise_bin" ls --installed 2>&1 | sed 's/^/    /'
fi

step "Recovery: serve asset 1 again and install"
printf '1\n' >plugin/artifact.txt || exit 2
rm -rf "$MISE_CACHE_DIR"
if "$mise_bin" install >"$tmp/recovery.log" 2>&1 \
    && [ "$(tool_version)" = "repro-tool 1" ]; then
    pass "installing again with asset 1 served recovers; repro-tool 1 runs"
else
    fail "recovery install"
    show "$tmp/recovery.log"
fi

echo
if [ "$failures" -eq 0 ]; then
    echo "RESULT: reproduced. A forced reinstall that fails the checksum"
    echo "check removes the previously working install of the same"
    echo "version, leaving nothing installed."
    exit 0
else
    echo "RESULT: $failures assertion(s) did not hold; see [FAIL] lines above."
    exit 1
fi
