#!/usr/bin/env bash
# Acceptance smoke test for the built artifact.
#
# The acceptance stage of the pipeline: the REAL binary, in a throwaway git repo,
# asserting the CLI contract both ways -- the conflict detector answers correctly,
# and every error path exits non-zero. Seconds, not minutes: ec is a resolver, it
# has no journey to walk.
#
# Usage: scripts/smoke.sh [path-to-binary]   (default: bin/ec)
set -euo pipefail

BIN="${1:-bin/ec}"
case "$BIN" in
  /*) ;;
  *) BIN="$PWD/$BIN" ;;
esac
[ -x "$BIN" ] || { echo "smoke: not an executable: $BIN" >&2; exit 1; }

ROOT="$(mktemp -d)"
trap 'rm -rf "$ROOT"' EXIT
# Hermetic: no real config, cache or state can leak in.
export HOME="$ROOT/home"
export XDG_CONFIG_HOME="$ROOT/config" XDG_CACHE_HOME="$ROOT/cache"
export XDG_DATA_HOME="$ROOT/data" XDG_STATE_HOME="$ROOT/state"
mkdir -p "$HOME" "$XDG_CONFIG_HOME"
# The resolver calls git; keep the ambient git config out of the assertions.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_CONFIG_NOSYSTEM=1

fail() { echo "smoke: FAIL: $*" >&2; exit 1; }
ok()   { echo "smoke: ok: $*"; }

WORK="$ROOT/repo"
mkdir -p "$WORK"
cd "$WORK"
git init -q .
git config user.email smoke@example.com
git config user.name Smoke
printf 'a\nb\n' > clean.txt
git add clean.txt
git commit -qm init

# --- happy path -------------------------------------------------------------
out="$("$BIN" --help 2>&1)" || fail "--help exited non-zero"
case "$out" in
  *Usage:*) ;;
  *) fail "--help does not print the usage: $out" ;;
esac
ok "--help prints the usage"

"$BIN" --check clean.txt >/dev/null || fail "--check said a clean file is conflicted"
ok "--check accepts a clean file"

# --- negative path ----------------------------------------------------------
# An error must be a non-zero exit, never a silent success.
printf '<<<<<<< HEAD\na\n=======\nb\n>>>>>>> other\n' > conflicted.txt
if "$BIN" --check conflicted.txt >/dev/null 2>&1; then
  fail "--check accepted a file with conflict markers"
fi
ok "--check rejects a file with conflict markers"

if "$BIN" --does-not-exist >/dev/null 2>&1; then fail "an unknown flag exited 0"; fi
ok "an unknown flag exits non-zero"

if "$BIN" --apply-all bogus-strategy conflicted.txt >/dev/null 2>&1; then
  fail "--apply-all accepted an unknown strategy"
fi
ok "an unknown strategy exits non-zero"

# Outside a repository the resolver cannot work, and it has to say so.
if ( cd "$ROOT" && "$BIN" --list >/dev/null 2>&1 ); then
  fail "--list outside a git repository exited 0"
fi
ok "outside a repository it exits non-zero"

echo "smoke: PASS ($BIN)"
