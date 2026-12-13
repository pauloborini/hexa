#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Paulo Borini
#
# docs-freshness.sh — triagem de atualização dos documentos Markdown versionados.
#
# A "data da última atualização" de cada documento é a data do último commit
# que o tocou (git ls-files + git log). O relatório mostra, por documento, essa
# data e quantos commits o repositório ganhou depois dela: commits posteriores
# são candidatos a ter deixado o documento velho, não prova de erro. A decisão
# de revisar é do leitor, seguindo _app-vault/docs/guides/documentation.md.
#
# Uso:
#   scripts/docs-freshness.sh                  tabela doc -> última atualização -> commits depois
#   scripts/docs-freshness.sh --since AAAA-MM-DD
#                                             commits do repositório desde a data de corte
#
# Nada aqui escreve em arquivo: a data vive no histórico do Git.

set -euo pipefail
cd "$(dirname "$0")/.."

usage() {
    sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'
    exit "${1:-0}"
}

SINCE=""
if [ "${1:-}" = "--since" ]; then
    SINCE="${2:-}"
    [ -n "$SINCE" ] || usage 2
elif [ $# -gt 0 ]; then
    usage 2
fi

if [ -n "$SINCE" ]; then
    echo "Commits desde $SINCE:"
    git log --since="$SINCE" --pretty=format:'%h %ad %s' --date=short
    echo
    exit 0
fi

# Registros e templates: a data é o conteúdo, não há frescor a revisar.
is_record() {
    case "$1" in
        CHANGELOG.md|*/receipts/*|*/fixtures/*) return 0 ;;
        *) return 1 ;;
    esac
}

printf '%-58s %-12s %-7s %s\n' "DOCUMENTO" "ÚLTIMA ATUALIZ." "DEPOIS" "OBS"
printf '%s\n' "----------------------------------------------------------------------------------------"

git ls-files '*.md' | sort | while IFS= read -r file; do
    read -r hash date subject <<<"$(git log -1 --format='%h|%ad|%s' --date=short -- "$file" | tr '|' ' ')"
    [ -n "${hash:-}" ] || continue
    behind="$(git rev-list --count "$hash..HEAD")"
    obs=""
    is_record "$file" && obs="registro/template"
    [ -n "$(git status --porcelain -- "$file")" ] && obs="${obs:+$obs; }modificado sem commit"
    printf '%-58s %-12s %-7s %s\n' "$file" "$date" "$behind" "$obs"
done
