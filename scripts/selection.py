from __future__ import annotations
import argparse
import os
import subprocess
from pathlib import Path

from .documents import (
    DRAFT_ARTICLES_DIR, PUBLISH_ARTICLES_DIR, NULL_GIT_SHA, PLATFORM_BY_FILENAME, ValidationError,
)


def is_supported_markdown_path(path: Path) -> bool:
    return path.name in PLATFORM_BY_FILENAME


def list_documents_under(repo_root: Path, articles_dir: Path) -> list[Path]:
    root = repo_root / articles_dir
    # 下書き専用や公開専用のリポジトリでも、存在するディレクトリ内の読取失敗は伝える。
    try:
        root.stat()
    except FileNotFoundError:
        if root.is_symlink():
            raise
        return []

    def unreadable(error):
        raise error

    paths = set()
    for folder, _, files in os.walk(root, onerror=unreadable):
        for name in files:
            if name in PLATFORM_BY_FILENAME:
                paths.add((Path(folder) / name).resolve(strict=True))
    return sorted(paths)


def list_publish_documents(repo_root: Path) -> list[Path]:
    return require_publish_documents(repo_root, list_documents_under(repo_root, PUBLISH_ARTICLES_DIR))


def is_publish_document(repo_root: Path, path: Path) -> bool:
    publish_root = (repo_root / PUBLISH_ARTICLES_DIR).resolve()
    return path.resolve().is_relative_to(publish_root)


def require_publish_documents(repo_root: Path, paths: list[Path]) -> list[Path]:
    invalid_paths = [path for path in paths if not is_publish_document(repo_root, path)]
    if invalid_paths:
        joined = ", ".join(str(path) for path in invalid_paths)
        raise ValidationError(
            "publish command only supports markdown files under blogs/publish/: "
            f"{joined}"
        )
    return paths


def list_all_documents(repo_root: Path) -> list[Path]:
    paths = list_documents_under(repo_root, DRAFT_ARTICLES_DIR)
    paths.extend(list_publish_documents(repo_root))
    return sorted(set(paths))


def resolve_paths(repo_root: Path, raw_paths: list[str]) -> list[Path]:
    resolved: list[Path] = []
    for raw_path in raw_paths:
        candidate = Path(raw_path)
        if not candidate.is_absolute():
            candidate = repo_root / candidate
        resolved.append(candidate.resolve())
    return sorted(set(resolved))


def changed_paths_from_git(repo_root: Path, base_sha: str | None, head_sha: str | None) -> list[Path]:
    if not base_sha or not head_sha:
        raise ValidationError("Specify --path, --all or a Git comparison base.")
    directory = str(PUBLISH_ARTICLES_DIR)
    if base_sha == NULL_GIT_SHA:
        cmd = ["git", "ls-files", "-z", "--", directory]
    else:
        cmd = ["git", "diff", "--name-only", "--diff-filter=ACMRT", "--no-renames",
               "-z", base_sha, head_sha, "--", directory]
    result = subprocess.check_output(cmd, cwd=repo_root)
    paths = set()
    for line in os.fsdecode(result).split("\0"):
        path = repo_root / line
        if line and is_supported_markdown_path(path):
            if not path.is_file():
                raise ValidationError(f"Selected file is missing: {line}")
            paths.add(path.resolve(strict=True))
    return require_publish_documents(repo_root, sorted(paths))


def select_documents(args: argparse.Namespace) -> list[Path]:
    repo_root = args.repo_root.resolve()
    if args.path:
        resolved_paths = resolve_paths(repo_root, args.path)
        if args.command == "publish":
            return require_publish_documents(repo_root, resolved_paths)
        return resolved_paths
    if args.command == "validate":
        if args.all:
            return list_all_documents(repo_root)
        return list_publish_documents(repo_root)
    if args.all:
        return list_publish_documents(repo_root)
    return changed_paths_from_git(repo_root, args.base_sha, args.head_sha)
