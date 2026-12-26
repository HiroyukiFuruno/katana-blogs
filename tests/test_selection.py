from __future__ import annotations

import argparse
import tempfile
import unittest
from pathlib import Path

from scripts.publish_articles import (
    ValidationError,
    list_all_documents,
    list_publish_documents,
    select_documents,
)


class SelectionTests(unittest.TestCase):
    @staticmethod
    def article(root: Path, directory: str) -> Path:
        path = root / "blogs" / directory / "example" / "qiita.md"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(
            f"""---
title: {directory.title()} Example
tags:
  - python
private: false
tweet: false
slide: false
item_id:
---

body
""",
            encoding="utf-8",
        )
        return path

    def test_list_all_documents_includes_draft_and_publish(self) -> None:
        with tempfile.TemporaryDirectory() as tmp_dir:
            repo_root = Path(tmp_dir)
            draft_path = self.article(repo_root, "draft")
            publish_path = self.article(repo_root, "publish")

            documents = list_all_documents(repo_root)

            self.assertEqual(documents, [draft_path.resolve(), publish_path.resolve()])

    def test_list_publish_documents_excludes_draft(self) -> None:
        with tempfile.TemporaryDirectory() as tmp_dir:
            repo_root = Path(tmp_dir)
            self.article(repo_root, "draft")
            publish_path = self.article(repo_root, "publish")

            documents = list_publish_documents(repo_root)

            self.assertEqual(documents, [publish_path.resolve()])

    def test_select_documents_rejects_draft_path_for_publish(self) -> None:
        with tempfile.TemporaryDirectory() as tmp_dir:
            repo_root = Path(tmp_dir)
            self.article(repo_root, "draft")

            args = argparse.Namespace(
                command="publish",
                path=["blogs/draft/example/qiita.md"],
                all=False,
                base_sha=None,
                head_sha="HEAD",
                repo_root=repo_root,
            )

            with self.assertRaises(ValidationError):
                select_documents(args)

    def test_select_documents_validate_defaults_to_publish_only(self) -> None:
        with tempfile.TemporaryDirectory() as tmp_dir:
            repo_root = Path(tmp_dir)
            publish_path = self.article(repo_root, "publish")
            self.article(repo_root, "draft")

            args = argparse.Namespace(
                command="validate",
                path=[],
                all=False,
                repo_root=repo_root,
            )

            self.assertEqual(select_documents(args), [publish_path.resolve()])


if __name__ == "__main__":
    unittest.main()
