#!/usr/bin/env bash
# Aponta o Git para os hooks versionados em `.githooks/`. Idempotente; config local.
set -euo pipefail

REPO_ROOT="$(git rev-parse --show-toplevel)"
HOOKS_DIR=".githooks"

if [ ! -d "$REPO_ROOT/$HOOKS_DIR" ]; then
  echo "[git-hooks] diretório $HOOKS_DIR/ ausente. Hooks NÃO instalados." >&2
  exit 1
fi

chmod +x "$REPO_ROOT/$HOOKS_DIR"/* 2>/dev/null || true
chmod +x "$REPO_ROOT/scripts/run-gate.mjs" "$REPO_ROOT/scripts/secret-scan-diff.mjs" 2>/dev/null || true
chmod +x "$REPO_ROOT/scripts/diff-check-range.sh" 2>/dev/null || true

git -C "$REPO_ROOT" config core.hooksPath "$HOOKS_DIR"
echo "[git-hooks] core.hooksPath = $HOOKS_DIR (pre-commit, pre-push ativos)"