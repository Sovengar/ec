#!/usr/bin/env bash
# init.sh — one idempotent entry point to set up a fresh clone.
#
# Everything a clone needs that git does NOT carry: the hook wiring lives in
# .git/config, which is machine state, so the scripts can be versioned while the
# activation still has to be performed once per machine. This script performs it.
#
# Usage: scripts/init.sh   (or 'make init')
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

echo "==> git hooks: core.hooksPath=.githooks"
git config core.hooksPath .githooks
chmod +x .githooks/* 2>/dev/null || true
echo "    pre-commit  -> gofmt on staged Go files + go vet (seconds)"
echo "    pre-push    -> OPT-IN: only runs with hooks.prepush=true (or PREPUSH=1)"

echo "==> Go toolchain"
want="$(awk '/^go /{print $2; exit}' go.mod)"
have="$(go env GOVERSION 2>/dev/null | sed 's/^go//' || true)"
if [ "${have%%.*}" = "${want%%.*}" ] && \
   [ "$(printf '%s' "$have" | cut -d. -f1,2)" = "$(printf '%s' "$want" | cut -d. -f1,2)" ]; then
  echo "    ok: go $have (go.mod pins $want, .mise.toml follows it)"
else
  echo "    MISMATCH: go ${have:-?} on PATH, go.mod pins $want" >&2
  echo "              run 'mise install' here, or 'mise exec go@$want -- make pre-push'" >&2
fi

echo "==> tools"
missing=0
for t in git go jq; do
  if command -v "$t" >/dev/null 2>&1; then
    echo "    ok: $t"
  else
    echo "    MISSING: $t" >&2
    missing=1
  fi
done
# The linter is resolved by the Makefile (go run ...@v2.13.2), so it is not required.
command -v golangci-lint >/dev/null 2>&1 || echo "    note: golangci-lint comes from 'make lint' (go run)"

if [ "$missing" -ne 0 ]; then
  echo "init: install the missing tools, then run this again" >&2
  exit 1
fi

echo "==> next"
echo "    make pre-push      # the CI commit stage, before you push"
echo "    make smoke         # acceptance on the built binary"
echo "    make watch-ci      # wait for the remote verdict (as a background job)"
echo "✓ repo ready"
