#!/usr/bin/env bash
# Whitespace/conflict markers no range enviado (pre-push).
set -euo pipefail

FROM=""
BASE=""
for arg in "$@"; do
  case "$arg" in
    --from=*) FROM="${arg#--from=}" ;;
    --base=*) BASE="${arg#--base=}" ;;
    *)
      echo "[diff-check] argumento desconhecido: $arg" >&2
      exit 2
      ;;
  esac
done

ZERO='0000000000000000000000000000000000000000'

if [ -z "$FROM" ]; then
  echo "[diff-check] --from ausente" >&2
  exit 2
fi

cd "$(git rev-parse --show-toplevel)"

resolve_base() {
  if [ -z "$BASE" ] || [ "$BASE" = "$ZERO" ]; then
    for candidate in origin/develop develop origin/main main; do
      if git rev-parse --verify "$candidate" >/dev/null 2>&1; then
        local mb
        mb="$(git merge-base "$candidate" "$FROM" 2>/dev/null || true)"
        if [ -n "$mb" ]; then
          echo "$mb"
          return 0
        fi
      fi
    done
    return 1
  fi
  echo "$BASE"
}

RANGE_BASE="$(resolve_base)" || {
  echo "[diff-check] sem merge-base para validar branch nova" >&2
  exit 1
}

echo "[diff-check] range ${RANGE_BASE}..${FROM}"
git diff --check "${RANGE_BASE}" "${FROM}"
echo "[diff-check] OK"