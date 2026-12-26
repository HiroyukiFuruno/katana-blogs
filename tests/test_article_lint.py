from pathlib import Path
import subprocess
import sys

import pytest

CLI = Path(__file__).resolve().parents[1] / "scripts/publish_articles.py"


@pytest.mark.parametrize("config", [
    "platforms: {zenn: {unit: utf-16}}",
    "headings: {levels: [7]}",
    "severity: {word: warning}",
    "body: {max: -1}",
    "titel: {max: 1}",
    "[]",
    "false",
    "null",
])
def test_invalid_configuration_prevents_publication(tmp_path, config):
    path = article(tmp_path)
    before = path.read_bytes()
    (tmp_path / "article-lint.yml").write_text(config)
    result = run(tmp_path, "publish", "--dry-run")
    assert result.returncode == 1
    assert "invalid lint configuration" in result.stderr
    assert path.read_bytes() == before


def article(root, title="🦊" * 35, text="## heading\nabc"):
    path = root / "blogs/publish/valid-article/zenn.md"
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(f"---\ntitle: {title}\nemoji: 🦊\ntype: tech\ntopics: [正本]\npublished: false\n---\n{text}\n")
    return path


def run(root, *args):
    return subprocess.run([sys.executable, CLI, *args, "--repo-root", root, "--all"],
                          capture_output=True, text=True, timeout=15)


def test_empty_code_and_frontmatter_are_excluded(tmp_path):
    path = article(tmp_path, text="## heading\n\n~~~\n## 正本\n~~~\nabc `正本`")
    (tmp_path / "article-lint.yml").write_text(
        "body: {min: 10, max: 10}\nheadings: {levels: [2], min: 1, max: 1}\nwords: [正本]\n")
    before = path.read_bytes()
    result = run(tmp_path, "validate")
    assert result.returncode == 0, result.stderr
    assert "正本" not in result.stderr
    assert path.read_bytes() == before


@pytest.mark.parametrize("command", [("validate",), ("publish", "--dry-run")])
def test_rejects_all_violations_before_publication(tmp_path, command):
    path = article(tmp_path, "🦊" * 35 + "a", "### heading\n\n正本")
    (tmp_path / "article-lint.yml").write_text(
        "body: {max: 8}\nheadings: {levels: [2], min: 1}\nwords: [正本]\n")
    before = path.read_bytes()
    result = run(tmp_path, *command)
    assert result.returncode == 1
    for expected in ("zenn.md:2", "71 > 70", "body", "9 > 8", "headings", "0 < 1", "zenn.md:10", "正本"):
        assert expected in result.stderr
    assert path.read_bytes() == before
    assert not (tmp_path / "articles").exists()
    assert not result.stdout


def test_warnings_allow_dry_run_and_keep_slug(tmp_path):
    path = article(tmp_path, "short", "正本")
    (tmp_path / "article-lint.yml").write_text("words: [正本]\nseverity: {words: warning}\n")
    before = path.read_bytes()
    result = run(tmp_path, "publish", "--dry-run")
    assert result.returncode == 0
    assert "warning" in result.stderr
    assert "valid-article" in result.stdout
    assert path.read_bytes() == before
    assert not (tmp_path / "articles").exists()


@pytest.mark.parametrize("command", [("validate",), ("publish", "--dry-run")])
def test_yaml_date_title_is_measured_as_iso_text(tmp_path, command):
    path = article(tmp_path, "2026-12-19")
    before = path.read_bytes()
    (tmp_path / "article-lint.yml").write_text("title: {min: 10, max: 10}\n")
    result = run(tmp_path, *command)
    assert result.returncode == 0, result.stderr
    assert path.read_bytes() == before


@pytest.mark.parametrize("command", [("validate",), ("publish", "--dry-run")])
def test_title_inherited_from_yaml_merge(tmp_path, command):
    path = article(tmp_path, "Example")
    path.write_text(path.read_text().replace("title: Example", "<<: {title: Example}"))
    before = path.read_bytes()
    result = run(tmp_path, *command)
    assert result.returncode == 0, result.stderr
    (tmp_path / "article-lint.yml").write_text("title: {max: 6}\n")
    result = run(tmp_path, *command)
    assert result.returncode == 1
    assert "zenn.md:2: error title: 7 > 6" in result.stderr
    assert path.read_bytes() == before
