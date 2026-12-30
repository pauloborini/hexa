#!/usr/bin/env python3
"""Valida a pasta ativa de issues: formato ISSUE-NNN, número único, **Estado:** presente.

A pasta ativa (.app-work/issues/) guarda só o que exige ação. O acervo histórico fica
fora dela (.app-work/private/) e não entra nesta conferência nem na numeração.
"""
import argparse
import re
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]

ISSUE_FILE_RE = re.compile(r"^ISSUE-(\d+)\.md$")
STATUS_RE = re.compile(r"^[ \t]*\*\*Estado:\*\*[ \t]*(\S.*)$", re.MULTILINE)


def format_issue_id(number):
    """Padding canônico: mínimo de três dígitos, sem truncar (999 -> 1000)."""
    return f"ISSUE-{number:03d}"


def issue_numbers(issues_dir):
    """Números das fichas ISSUE-*.md na pasta, ordenados pelo valor numérico."""
    numbers = []
    for path in Path(issues_dir).glob("ISSUE-*.md"):
        match = ISSUE_FILE_RE.match(path.name)
        if match:
            numbers.append(int(match.group(1)))
    return sorted(numbers)


def next_issue_id(numbers):
    """Próxima identificação livre; pasta vazia começa em ISSUE-001."""
    return format_issue_id(max(numbers) + 1 if numbers else 1)


def check(issues_dir):
    """Devolve a lista de erros; lista vazia significa gate verde."""
    issues_dir = Path(issues_dir)
    if not issues_dir.is_dir():
        return [f"pasta de issues ausente: {issues_dir}"]

    errors = []
    seen = {}
    for path in sorted(issues_dir.glob("ISSUE-*.md"), key=lambda p: p.name):
        match = ISSUE_FILE_RE.match(path.name)
        if not match:
            errors.append(f"{path.name}: nome fora do formato ISSUE-NNN")
            continue
        digits = match.group(1)
        if len(digits) < 3:
            errors.append(f"{path.name}: número com menos de três dígitos")
            continue
        number = int(digits)
        if number in seen:
            errors.append(
                f"{format_issue_id(number)}: número duplicado ({seen[number]} e {path.name})"
            )
            continue
        seen[number] = path.name
        if not STATUS_RE.search(path.read_text(encoding="utf-8")):
            errors.append(f"{path.stem}: sem campo **Estado:**")
    return errors


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--issues-dir", type=Path, default=REPO / ".app-work" / "issues")
    args = parser.parse_args(argv)
    errors = check(args.issues_dir)
    for error in errors:
        print(f"ERRO {error}")
    if errors:
        print(f"{len(errors)} erro(s)")
        return 1
    numbers = issue_numbers(args.issues_dir)
    print(f"OK: {len(numbers)} issues ativas; próxima: {next_issue_id(numbers)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
