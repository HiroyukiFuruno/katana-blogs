from __future__ import annotations
import re
from dataclasses import dataclass
from datetime import date, datetime, timedelta, timezone
from pathlib import Path
from typing import Any

import yaml

JST = timezone(timedelta(hours=9))
FRONTMATTER_RE = re.compile(r"\A---\n(.*?)\n---\n?(.*)\Z", re.DOTALL)
NULL_GIT_SHA = "0" * 40
PLATFORM_BY_FILENAME = {
    "qiita.md": "qiita",
    "zenn.md": "zenn",
}
DRAFT_ARTICLES_DIR = Path("blogs/draft")
PUBLISH_ARTICLES_DIR = Path("blogs/publish")


class ValidationError(Exception):
    pass


@dataclass
class MarkdownDocument:
    path: Path
    platform: str
    metadata: dict[str, Any]
    body: str


def normalize_scalar(value: Any) -> Any:
    if isinstance(value, datetime):
        return value.isoformat()
    if isinstance(value, date):
        return value.isoformat()
    return value


def normalize_for_dump(value: Any) -> Any:
    if isinstance(value, dict):
        return {key: normalize_for_dump(item) for key, item in value.items()}
    if isinstance(value, list):
        return [normalize_for_dump(item) for item in value]
    return normalize_scalar(value)


def require_string(metadata: dict[str, Any], key: str) -> str:
    value = normalize_scalar(metadata.get(key))
    if not isinstance(value, str) or not value.strip():
        raise ValidationError(f"{key} must be a non-empty string.")
    return value.strip()


def optional_string(metadata: dict[str, Any], key: str) -> str | None:
    value = normalize_scalar(metadata.get(key))
    if value is None:
        return None
    if not isinstance(value, str) or not value.strip():
        raise ValidationError(f"{key} must be a non-empty string when provided.")
    return value.strip()


def require_bool(metadata: dict[str, Any], key: str) -> bool:
    value = metadata.get(key)
    if not isinstance(value, bool):
        raise ValidationError(f"{key} must be true or false.")
    return value


def optional_bool(metadata: dict[str, Any], key: str, default: bool = False) -> bool:
    value = metadata.get(key, default)
    if not isinstance(value, bool):
        raise ValidationError(f"{key} must be true or false.")
    return value


def require_list(metadata: dict[str, Any], key: str) -> list[Any]:
    value = metadata.get(key)
    if not isinstance(value, list) or not value:
        raise ValidationError(f"{key} must be a non-empty list.")
    return value


def parse_frontmatter(raw: str) -> tuple[dict[str, Any], str]:
    match = FRONTMATTER_RE.match(raw)
    if match is None:
        raise ValidationError("Markdown file must start with YAML frontmatter.")

    try:
        metadata = yaml.safe_load(match.group(1))
    except yaml.YAMLError as error:
        raise ValidationError(f"Invalid YAML frontmatter: {error}") from error
    if not isinstance(metadata, dict):
        raise ValidationError("Frontmatter must decode to a YAML object.")

    body = match.group(2).strip()
    if not body:
        raise ValidationError("Markdown body must not be empty.")

    return metadata, body


def load_document(path: Path) -> MarkdownDocument:
    platform = PLATFORM_BY_FILENAME.get(path.name)
    if platform is None:
        raise ValidationError(f"Unsupported markdown filename: {path.name}")

    metadata, body = parse_frontmatter(path.read_text(encoding="utf-8"))
    return MarkdownDocument(path=path, platform=platform, metadata=metadata, body=body)


def dump_document(document: MarkdownDocument) -> None:
    metadata = normalize_for_dump(document.metadata)
    rendered_metadata = yaml.safe_dump(
        metadata,
        allow_unicode=True,
        sort_keys=False,
        default_flow_style=False,
    ).strip()
    rendered = f"---\n{rendered_metadata}\n---\n\n{document.body.rstrip()}\n"
    document.path.write_text(rendered, encoding="utf-8")


def validate_qiita_document(document: MarkdownDocument) -> None:
    require_string(document.metadata, "title")
    tags = require_list(document.metadata, "tags")
    for tag in tags:
        if isinstance(tag, str):
            if not tag.strip():
                raise ValidationError("Qiita tags must not contain empty strings.")
            continue

        if not isinstance(tag, dict):
            raise ValidationError("Qiita tags must be strings or {name, versions} objects.")

        name = normalize_scalar(tag.get("name"))
        versions = tag.get("versions", [])
        if not isinstance(name, str) or not name.strip():
            raise ValidationError("Qiita tag objects require a non-empty name.")
        if not isinstance(versions, list):
            raise ValidationError("Qiita tag versions must be a list.")
        for version in versions:
            if not isinstance(normalize_scalar(version), str):
                raise ValidationError("Qiita tag versions must contain only strings.")

    optional_bool(document.metadata, "private")
    optional_bool(document.metadata, "tweet")
    optional_bool(document.metadata, "slide")
    optional_string(document.metadata, "item_id")


def validate_zenn_document(document: MarkdownDocument) -> None:
    require_string(document.metadata, "title")
    require_string(document.metadata, "emoji")
    require_string(document.metadata, "type")
    topics = require_list(document.metadata, "topics")
    for topic in topics:
        if not isinstance(normalize_scalar(topic), str) or not str(topic).strip():
            raise ValidationError("Zenn topics must be non-empty strings.")

    require_bool(document.metadata, "published")
    optional_string(document.metadata, "slug")


def validate_document(document: MarkdownDocument) -> None:
    if document.platform == "qiita":
        validate_qiita_document(document)
        return

    if document.platform == "zenn":
        validate_zenn_document(document)
        return

    raise ValidationError(f"Unsupported platform: {document.platform}")
