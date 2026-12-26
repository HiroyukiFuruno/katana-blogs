"""投稿先の仕様と編集上の条件を分け、原稿を変更せずに診断する。"""
from pathlib import Path
import sys

from markdown_it import MarkdownIt
import yaml

from .documents import FRONTMATTER_RE, ValidationError, require_string

DEFAULTS = Path(__file__).resolve().parents[1] / "article-lint.yml"


def read_settings(path):
    data = yaml.safe_load(path.read_text(encoding="utf-8"))
    if not isinstance(data, dict):
        raise ValueError(f"{path} must contain a YAML mapping")
    return data


def settings(root):
    path = root / "article-lint.yml"
    try:
        config = read_settings(DEFAULTS)
        if path.resolve() != DEFAULTS:
            try:
                config.update(read_settings(path))
            except FileNotFoundError:
                if path.is_symlink():
                    raise
        if not isinstance(config, dict) or set(config) - {"body", "title", "headings", "platforms", "severity", "words"}:
            raise ValueError("unknown rule")
        for rule in ["body", "title", "headings", "platforms", "severity"]:
            if not isinstance(config[rule], dict):
                raise ValueError(rule)
        if set(config["platforms"]) - {"qiita", "zenn"}:
            raise ValueError("platforms")
        rules = {key: config[key] for key in ("body", "title", "headings")}
        for name, bounds in {**rules, **config["platforms"]}.items():
            keys = {"min", "max"}
            if name == "headings":
                keys.add("levels")
            if name in config["platforms"]:
                keys.add("unit")
            if not isinstance(bounds, dict) or set(bounds) - keys:
                raise ValueError("unsupported limits")
            if bounds.get("unit", "codepoint") not in ("codepoint", "utf16"):
                raise ValueError("unit")
            if any(type(bounds[k]) is not int or bounds[k] < 0 for k in ("min", "max") if k in bounds):
                raise ValueError("invalid limits")
            if bounds.get("min", 0) > bounds.get("max", sys.maxsize):
                raise ValueError("inconsistent limits")
        levels = config["headings"].get("levels")
        if not isinstance(levels, list) or not levels or not all(type(n) is int and 1 <= n <= 6 for n in levels):
            raise ValueError("headings.levels")
        if not isinstance(config["words"], list) or not all(isinstance(w, str) and w for w in config["words"]):
            raise ValueError("words")
        if set(config["severity"]) - {"title", "body", "headings", "words", "zenn.title", "qiita.title"}:
            raise ValueError("severity rule")
        if any(v not in ("warning", "error") for v in config["severity"].values()):
            raise ValueError("severity")
        return config
    except (ValueError, TypeError, KeyError, yaml.YAMLError) as exc:
        raise ValidationError(f"{path}: invalid lint configuration: {exc}") from exc


def title_source_line(frontmatter):
    loader = yaml.SafeLoader(frontmatter)
    try:
        root = loader.get_single_node()
        # 読み込み時のマージ順を再現し、上書き後のタイトルの行を示す。
        loader.flatten_mapping(root)
        for key, _ in reversed(root.value):
            if key.value == "title":
                return key.start_mark.line + 2
        raise ValidationError("title key missing from frontmatter")
    finally:
        loader.dispose()


def diagnostics(document, config):
    raw = document.path.read_text(encoding="utf-8")
    match = FRONTMATTER_RE.match(raw)
    if not match:
        raise ValidationError(f"{document.path}: missing frontmatter")
    title = require_string(document.metadata, "title")
    title_line = title_source_line(match[1])
    body_line = raw.count("\n", 0, match.start(2)) + 1

    def bounds(rule, measured, limits, line):
        for key, sign, violates in (("min", "<", int.__lt__), ("max", ">", int.__gt__)):
            if key in limits and violates(measured, limits[key]):
                yield line, rule, f"{measured} {sign} {limits[key]}"

    yield from bounds("title", len(title), config["title"], title_line)
    limits = config["platforms"].get(document.platform, {})
    size = len(title.encode("utf-16-le")) // 2 if limits.get("unit") == "utf16" else len(title)
    yield from bounds(document.platform + ".title", size, limits, title_line)
    text = [(title_line, title)]
    headings = []
    for token in MarkdownIt("commonmark").parse(match[2]):
        if token.type == "heading_open" and int(token.tag[1:]) in config["headings"]["levels"]:
            headings.append(body_line + token.map[0])
        if token.type != "inline":
            continue
        line = body_line + token.map[0]
        for part in token.children:
            if part.type in ("hardbreak", "softbreak"):
                line += 1
            if part.type == "text":
                text.append((line, part.content))
    count = sum(not ch.isspace() for _, value in text[1:] for ch in value)
    yield from bounds("body", count, config["body"], body_line)
    yield from bounds("headings", len(headings), config["headings"], headings[-1] if headings else body_line)
    for line, value in text:
        for word in config["words"]:
            if word in value:
                yield line, "words", word


def lint(documents, root):
    config = settings(root)
    failed = False
    for doc in documents:
        for line, rule, message in diagnostics(doc, config):
            severity = config["severity"].get(rule, "error")
            print(f"{doc.path}:{line}: {severity} {rule}: {message}", file=sys.stderr)
            failed |= severity == "error"
    if failed:
        raise ValidationError("Article lint failed.")
