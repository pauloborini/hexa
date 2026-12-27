#!/usr/bin/env python3
"""Testes do gate de issues ativas: formato, número único, Estado, próximo ID."""
import tempfile
import unittest
from pathlib import Path

import check_index

REPO = Path(__file__).resolve().parents[2]


def issue_text(iid, estado="aberto"):
    lines = [f"# {iid}: fixture", "", "**Data:** 2026-12-19", ""]
    if estado is not None:
        lines.append(f"**Estado:** {estado}")
    return "\n".join(lines) + "\n"


class CheckIndexTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.issues_dir = Path(self._tmp.name) / "issues"
        self.issues_dir.mkdir()

    def tearDown(self):
        self._tmp.cleanup()

    def write(self, filename, estado="aberto"):
        iid = filename.removesuffix(".md")
        (self.issues_dir / filename).write_text(issue_text(iid, estado), encoding="utf-8")

    def test_readme_states_id_format_and_eligibility(self):
        readme = REPO / ".app-work" / "issues" / "README.md"
        if not readme.is_file():
            self.skipTest("Protocolo local de issues ausente")
        text = readme.read_text(encoding="utf-8")
        self.assertIn("no mínimo três dígitos", text)
        self.assertIn("ISSUE-1000", text)
        self.assertIn("versão distribuída", text)

    def test_empty_dir_passes_and_next_id_is_001(self):
        self.assertEqual(check_index.check(self.issues_dir), [])
        self.assertEqual(check_index.issue_numbers(self.issues_dir), [])
        self.assertEqual(check_index.next_issue_id([]), "ISSUE-001")
        self.assertEqual(check_index.main(["--issues-dir", str(self.issues_dir)]), 0)

    def test_matching_tree_passes(self):
        self.write("ISSUE-001.md")
        self.write("ISSUE-002.md", "corrigido, aguarda prova: confirmação no app instalado")
        self.assertEqual(check_index.check(self.issues_dir), [])
        self.assertEqual(check_index.next_issue_id(check_index.issue_numbers(self.issues_dir)), "ISSUE-003")

    def test_missing_estado_fails(self):
        self.write("ISSUE-001.md", estado=None)
        errors = check_index.check(self.issues_dir)
        self.assertTrue(any("ISSUE-001" in e and "Estado" in e for e in errors), errors)
        self.assertEqual(check_index.main(["--issues-dir", str(self.issues_dir)]), 1)

    def test_short_number_fails(self):
        self.write("ISSUE-01.md")
        errors = check_index.check(self.issues_dir)
        self.assertTrue(any("três dígitos" in e for e in errors), errors)

    def test_numeric_duplicate_fails(self):
        self.write("ISSUE-001.md")
        self.write("ISSUE-0001.md")
        errors = check_index.check(self.issues_dir)
        self.assertTrue(any("duplicado" in e for e in errors), errors)

    def test_999_goes_to_1000_without_truncation(self):
        self.assertEqual(check_index.format_issue_id(999), "ISSUE-999")
        self.assertEqual(check_index.format_issue_id(1000), "ISSUE-1000")
        self.assertEqual(check_index.next_issue_id([999]), "ISSUE-1000")

    def test_numbers_sort_numerically(self):
        self.write("ISSUE-999.md")
        self.write("ISSUE-1000.md")
        self.assertEqual(check_index.issue_numbers(self.issues_dir), [999, 1000])
        self.assertEqual(
            check_index.next_issue_id(check_index.issue_numbers(self.issues_dir)), "ISSUE-1001"
        )


if __name__ == "__main__":
    unittest.main()
