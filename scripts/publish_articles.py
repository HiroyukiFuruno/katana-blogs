#!/usr/bin/env python3
from __future__ import annotations

import argparse
import json
import subprocess
import sys
from pathlib import Path

if __package__ in (None, ""):
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from scripts.article_lint import lint
from scripts.documents import ValidationError, load_document, validate_document
from scripts.publication import build_qiita_payload, publish_document
from scripts.selection import list_all_documents, list_publish_documents, select_documents


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description=(
            "Validate article markdown files under blogs/draft and blogs/publish, "
            "and publish only blogs/publish."
        )
    )
    subparsers = parser.add_subparsers(dest="command", required=True)

    publish_parser = subparsers.add_parser("publish", help="Publish selected markdown files.")
    publish_parser.add_argument(
        "--path",
        action="append",
        default=[],
        help="Relative or absolute path to a markdown file. Repeat for multiple files.",
    )
    publish_parser.add_argument(
        "--all",
        action="store_true",
        help="Publish every supported markdown file under blogs/publish/.",
    )
    publish_parser.add_argument(
        "--base-sha",
        help="Base git SHA used to detect changed files. Omit to require --path or --all.",
    )
    publish_parser.add_argument(
        "--head-sha",
        default="HEAD",
        help="Head git SHA used to detect changed files. Defaults to HEAD.",
    )
    publish_parser.add_argument(
        "--dry-run",
        action="store_true",
        help="Build and print API requests without calling the remote platforms.",
    )
    publish_parser.add_argument(
        "--repo-root",
        type=Path,
        default=Path.cwd(),
        help="Repository root. Defaults to the current directory.",
    )

    validate_parser = subparsers.add_parser("validate", help="Validate selected markdown files.")
    validate_parser.add_argument(
        "--path",
        action="append",
        default=[],
        help="Relative or absolute path to a markdown file. Repeat for multiple files.",
    )
    validate_parser.add_argument(
        "--all",
        action="store_true",
        help="Validate every supported markdown file under blogs/draft/ and blogs/publish/.",
    )
    validate_parser.add_argument(
        "--repo-root",
        type=Path,
        default=Path.cwd(),
        help="Repository root. Defaults to the current directory.",
    )

    return parser.parse_args()


def run_validate(args: argparse.Namespace) -> int:
    documents = [load_document(path) for path in select_documents(args)]
    for document in documents:
        validate_document(document)
    lint(documents, args.repo_root)
    print(json.dumps({"validated": [str(document.path) for document in documents]}, ensure_ascii=False, indent=2))
    return 0


def run_publish(args: argparse.Namespace) -> int:
    paths = select_documents(args)
    if not paths:
        print("No article markdown files selected.", file=sys.stderr)
        return 0

    documents = [load_document(path) for path in paths]
    for document in documents:
        validate_document(document)
    lint(documents, args.repo_root)
    summaries = []
    for document in documents:
        summaries.append(publish_document(document, dry_run=args.dry_run, repo_root=args.repo_root))

    print(json.dumps(summaries, ensure_ascii=False, indent=2))
    return 0


def main() -> int:
    args = parse_args()
    try:
        if args.command == "validate":
            return run_validate(args)
        if args.command == "publish":
            return run_publish(args)
        raise RuntimeError(f"Unsupported command: {args.command}")
    except (ValidationError, RuntimeError, subprocess.CalledProcessError) as exc:
        print(str(exc), file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
