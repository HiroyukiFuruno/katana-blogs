from __future__ import annotations
import argparse
import subprocess
from pathlib import Path

from .documents import (
    DRAFT_ARTICLES_DIR, PUBLISH_ARTICLES_DIR, NULL_GIT_SHA, PLATFORM_BY_FILENAME, ValidationError,
)


def is_supported_markdown_path(path: Path) -> bool:
    return path.name in PLATFORM_BY_FILENAME


def list_documents_under(repo_root: Path, articles_dir: Path) -> list[Path]:
    paths = list((repo_root / articles_dir).glob("**/qiita.md"))
    paths.extend((repo_root / articles_dir).glob("**/zenn.md"))
    return sorted({path.resolve() for path in paths})


def list_publish_documents(repo_root: Path) -> list[Path]:
    return list_documents_under(repo_root, PUBLISH_ARTICLES_DIR)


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
    if base_sha and base_sha != NULL_GIT_SHA:
        cmd = ["git", "diff", "--name-only", base_sha, head_sha or "HEAD", "--", str(PUBLISH_ARTICLES_DIR)]
    else:
        cmd = ["git", "ls-files", str(PUBLISH_ARTICLES_DIR)]

    result = subprocess.run(
        cmd,
        cwd=repo_root,
        check=True,
        capture_output=True,
        text=True,
    )
    paths: list[Path] = []
    for line in result.stdout.splitlines():
        relative_path = Path(line)
        if is_supported_markdown_path(relative_path):
            candidate = (repo_root / relative_path).resolve()
            if candidate.exists():
                paths.append(candidate)
    return sorted(set(paths))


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
    return changed_paths_from_git(repo_root, getattr(args, "base_sha", None), getattr(args, "head_sha", None))
