from __future__ import annotations
import json
import os
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any

from .documents import (
    MarkdownDocument, dump_document, normalize_scalar, optional_bool, optional_string,
    require_bool, require_list, require_string, validate_document,
)


def build_qiita_tags(raw_tags: list[Any]) -> list[dict[str, Any]]:
    tags: list[dict[str, Any]] = []
    for raw_tag in raw_tags:
        if isinstance(raw_tag, str):
            tags.append({"name": raw_tag.strip(), "versions": []})
            continue

        tags.append(
            {
                "name": str(normalize_scalar(raw_tag["name"])).strip(),
                "versions": [
                    str(normalize_scalar(version)).strip()
                    for version in raw_tag.get("versions", [])
                    if str(normalize_scalar(version)).strip()
                ],
            }
        )
    return tags


def build_qiita_payload(document: MarkdownDocument) -> dict[str, Any]:
    metadata = document.metadata
    return {
        "title": require_string(metadata, "title"),
        "body": document.body,
        "tags": build_qiita_tags(require_list(metadata, "tags")),
        "private": optional_bool(metadata, "private"),
        "tweet": optional_bool(metadata, "tweet"),
        "slide": optional_bool(metadata, "slide"),
    }


def request_json(
    url: str,
    method: str,
    payload: dict[str, Any] | None,
    headers: dict[str, str],
) -> dict[str, Any]:
    data = None if payload is None else json.dumps(payload, ensure_ascii=False).encode("utf-8")
    request = urllib.request.Request(
        url=url,
        data=data,
        headers=headers,
        method=method,
    )
    try:
        with urllib.request.urlopen(request) as response:
            if response.status == 204:
                return {}
            body = response.read().decode("utf-8")
            return json.loads(body) if body else {}
    except urllib.error.HTTPError as exc:
        body = exc.read().decode("utf-8", errors="replace")
        raise RuntimeError(f"{method} {url} returned HTTP {exc.code}: {body}") from exc


def publish_qiita(document: MarkdownDocument, dry_run: bool) -> dict[str, Any]:
    payload = build_qiita_payload(document)
    item_id = optional_string(document.metadata, "item_id")
    method = "PATCH" if item_id else "POST"
    endpoint = "https://qiita.com/api/v2/items"
    if item_id:
        endpoint = f"{endpoint}/{item_id}"

    if dry_run:
        return {
            "path": str(document.path),
            "platform": document.platform,
            "action": "update" if item_id else "create",
            "request": {
                "method": method,
                "url": endpoint,
                "json": payload,
            },
            "frontmatter_updated": False,
        }

    token = os.environ.get("QIITA_ACCESS_TOKEN")
    if not token:
        raise RuntimeError("Environment variable QIITA_ACCESS_TOKEN is not set.")

    result = request_json(
        url=endpoint,
        method=method,
        payload=payload,
        headers={
            "Authorization": f"Bearer {token}",
            "Content-Type": "application/json",
        },
    )
    new_item_id = result.get("id")
    frontmatter_updated = False
    if isinstance(new_item_id, str) and new_item_id and new_item_id != item_id:
        document.metadata["item_id"] = new_item_id
        dump_document(document)
        frontmatter_updated = True

    return {
        "path": str(document.path),
        "platform": document.platform,
        "action": "update" if item_id else "create",
        "item_id": new_item_id or item_id,
        "url": result.get("url"),
        "frontmatter_updated": frontmatter_updated,
    }


def publish_zenn(document: MarkdownDocument, dry_run: bool, repo_root: Path) -> dict[str, Any]:
    original_slug = optional_string(document.metadata, "slug")
    slug = original_slug or document.path.parent.name
    published = require_bool(document.metadata, "published")

    article_path = repo_root / "articles" / f"{slug}.md"

    if dry_run:
        return {
            "path": str(document.path),
            "platform": document.platform,
            "action": "update" if original_slug else "create",
            "slug": slug,
            "published": published,
            "dest_path": str(article_path.resolve()),
            "frontmatter_updated": False,
        }

    # Ensure articles directory exists
    article_path.parent.mkdir(parents=True, exist_ok=True)

    frontmatter_updated = False
    if slug != original_slug:
        document.metadata["slug"] = slug
        dump_document(document)
        frontmatter_updated = True

    # Copy the content (which might have updated frontmatter now)
    article_path.write_text(document.path.read_text(encoding="utf-8"), encoding="utf-8")

    return {
        "path": str(document.path),
        "platform": document.platform,
        "action": "update" if original_slug else "create",
        "slug": slug,
        "published": published,
        "dest_path": str(article_path.resolve()),
        "frontmatter_updated": frontmatter_updated,
    }


def publish_document(document: MarkdownDocument, dry_run: bool, repo_root: Path) -> dict[str, Any]:
    validate_document(document)
    if document.platform == "qiita":
        return publish_qiita(document, dry_run=dry_run)
    if document.platform == "zenn":
        return publish_zenn(document, dry_run=dry_run, repo_root=repo_root)
    raise RuntimeError(f"Unsupported platform: {document.platform}")
