"""入力や投稿結果が欠けたまま成功にならないことを検査する。"""
import argparse
import subprocess

import pytest

from scripts.documents import ValidationError, parse_frontmatter
from scripts.publication import parse_item
from scripts.selection import changed_paths_from_git, select_documents


@pytest.mark.parametrize("metadata", ["false", "[]", "0", "null", '"str', "''"])
def test_invalid_frontmatter_is_not_an_empty_mapping(metadata):
    with pytest.raises(ValidationError):
        parse_frontmatter(f"---\n{metadata}\n---\ntext")


def test_publish_requires_a_selection(tmp_path):
    subprocess.run(["git", "init", "-q", tmp_path], check=True)
    args = argparse.Namespace(command="publish", repo_root=tmp_path, path=[], all=False,
                              base_sha=None, head_sha="HEAD")
    with pytest.raises(ValidationError):
        select_documents(args)


def test_publish_resolves_non_ascii_paths_and_rejects_missing_input(tmp_path):
    subprocess.run(["git", "init", "-q", tmp_path], check=True)
    article = tmp_path / "blogs/publish/日本語/qiita.md"
    article.parent.mkdir(parents=True)
    article.write_text("text")
    subprocess.run(["git", "add", "."], cwd=tmp_path, check=True)
    assert changed_paths_from_git(tmp_path, "0" * 40, "HEAD") == [article.resolve()]
    article.unlink()
    with pytest.raises(ValidationError):
        changed_paths_from_git(tmp_path, "0" * 40, "HEAD")


@pytest.mark.parametrize("raw", [b"", b"null", b"[]", b"{}", b'{"id":false}', b'{"id":" "}'])
def test_response_requires_an_article_id(raw):
    with pytest.raises(RuntimeError):
        parse_item(raw)


def test_returned_item_is_preserved():
    assert parse_item(b'{"id":"article","url":"test"}') == {"id": "article", "url": "test"}
