"""obsidian-vault: the vault checks shared by vault-check and vault-hook.

Standard library only, Python 3.9+. A vault is a folder of Markdown notes; its
conventions come from .vault.json at its root (see config.example.json), with
the defaults below when that file is absent.
"""
from __future__ import annotations

import copy
import datetime
import fnmatch
import json
import os
import re
import unicodedata
import urllib.parse
from collections import defaultdict

CONFIG_NAME = ".vault.json"

# Report order. Every check is "error", "warn" or "off", overridable in .vault.json.
CHECKS = ("frontmatter", "duplicates", "wikilinks", "attachments", "anchors", "index", "tables",
          "orphan-attachments")
SEVERITIES = ("error", "warn", "off")

DEFAULTS = {
    "fields": ["created", "updated", "tags", "aliases", "status", "type", "sources"],
    "statuses": ["draft", "active", "archived"],
    "types": ["reference", "source", "synthesis", "index", "entity", "concept", "comparison"],
    "exempt_files": ["README.md", "CLAUDE.md", "log.md"],
    "duplicate_ok": ["Index"],
    "indexes": [{"path": "Index.md", "covers": ""}],
    "inbox": "Inbox",
    "log": "log.md",
    "ignore": [],
    "external": [],
    "checks": {c: "error" for c in CHECKS} | {"orphan-attachments": "warn"},
}

DATE = re.compile(r"^\d{4}-\d{2}-\d{2}$")
FRONTMATTER = re.compile(r"\A---[ \t]*\n(?:(.*?)\n)?---[ \t]*(?:\n|\Z)", re.S)
FM_KEY = re.compile(r"^([A-Za-z_][\w-]*)[ \t]*:(?:[ \t]+(.*?))?[ \t]*$")
FM_ITEM = re.compile(r"^[ \t]*-(?:[ \t]+(.*?))?[ \t]*$")
FENCE = re.compile(r"^[ \t]*(`{3,}|~{3,})(.*)$")
INLINE_CODE = re.compile(r"(`+)(?!`).+?(?<!`)\1(?!`)")
WIKILINK = re.compile(r"(!?)\[\[([^\[\]\n]*)\]\]")
MDLINK = re.compile(r"!?\[[^\]\n]*\]\(\s*<?([^)\s>]+)>?(?:\s+[\"'][^\"'\n]*[\"'])?\s*\)")
HEADING = re.compile(r"^[ \t]{0,3}(#{1,6})[ \t]+(.*?)(?:[ \t]+#+)?[ \t]*$")
BLOCK_ID = re.compile(r"(?:^|\s)\^([A-Za-z0-9-]+)[ \t]*$")
ALIAS_PIPE = re.compile(r"\[\[[^\]\n]*?(?<!\\)\|")
SEPARATOR = re.compile(r"\|?[\s:\-|]+\|?")
EXTENSION = re.compile(r"\.[A-Za-z0-9]{1,5}$")
MASK = "\x01"


class ConfigError(Exception):
    """.vault.json is unreadable or does not match the schema: fail closed."""


def nfc(s: str) -> str:
    # macOS may hand back decomposed filenames (й as и + U+0306) that never equal
    # the composed text typed in a note, so every name and text is compared in NFC.
    return unicodedata.normalize("NFC", s)


# --- configuration -----------------------------------------------------------

def _str_list(key, value):
    if not isinstance(value, list) or not all(isinstance(v, str) for v in value):
        raise ConfigError(f'"{key}" must be a list of strings')
    return value


def load_config(root: str) -> dict:
    """The vault's settings: DEFAULTS overlaid with .vault.json, validated."""
    cfg = copy.deepcopy(DEFAULTS)
    path = os.path.join(root, CONFIG_NAME)
    if not os.path.exists(path):
        return cfg
    try:
        with open(path, encoding="utf-8") as fh:
            data = json.load(fh)
    except (OSError, ValueError) as e:
        raise ConfigError(f"{CONFIG_NAME} is not valid JSON: {e}") from None
    if not isinstance(data, dict):
        raise ConfigError(f"{CONFIG_NAME} must hold a JSON object")
    for key, value in data.items():
        if key not in DEFAULTS:
            raise ConfigError(f'unknown key "{key}" (known: {", ".join(DEFAULTS)})')
        if key in ("fields", "statuses", "types", "exempt_files", "duplicate_ok", "ignore", "external"):
            cfg[key] = _str_list(key, value)
        elif key in ("inbox", "log"):
            if not isinstance(value, str):
                raise ConfigError(f'"{key}" must be a string ("" for none)')
            cfg[key] = value.strip("/")
        elif key == "indexes":
            if not isinstance(value, list):
                raise ConfigError('"indexes" must be a list of {"path", "covers"} objects')
            for ix in value:
                if (not isinstance(ix, dict) or set(ix) != {"path", "covers"}
                        or not all(isinstance(v, str) for v in ix.values())):
                    raise ConfigError('each "indexes" entry must be {"path": "...", "covers": "..."}')
            cfg[key] = [{"path": ix["path"].strip("/"), "covers": ix["covers"].strip("/")} for ix in value]
        elif key == "checks":
            if not isinstance(value, dict):
                raise ConfigError('"checks" must map a check name to "error", "warn" or "off"')
            for check, sev in value.items():
                if check not in CHECKS:
                    raise ConfigError(f'unknown check "{check}" (known: {", ".join(CHECKS)})')
                if sev not in SEVERITIES:
                    raise ConfigError(f'check "{check}" must be "error", "warn" or "off", not {sev!r}')
                cfg["checks"][check] = sev
    if len(set(cfg["fields"])) != len(cfg["fields"]):
        raise ConfigError('"fields" lists a field twice')
    # The skills write to these, and an external folder is read-only.
    for key, path in [("log", cfg["log"]), ("inbox", cfg["inbox"])] + [("indexes", ix["path"]) for ix in cfg["indexes"]]:
        if path and matches(path, cfg["external"]):
            raise ConfigError(f'"{key}" ({path}) is inside an external folder')
    return cfg


def matches(rel: str, patterns: list) -> bool:
    """Whether a vault-relative path matches a glob, or lies under a folder one names."""
    rel = nfc(rel)
    for pat in patterns:
        pat = nfc(pat).strip("/")
        if fnmatch.fnmatchcase(rel, pat) or rel.startswith(pat + "/"):
            return True
    return False


# --- parsing -----------------------------------------------------------------

def unquote(s: str) -> str:
    s = s.strip()
    if len(s) >= 2 and s[0] == s[-1] == '"':
        return s[1:-1].replace('\\"', '"').replace("\\\\", "\\")
    if len(s) >= 2 and s[0] == s[-1] == "'":
        return s[1:-1].replace("''", "'")
    return s


def parse_flow_list(raw: str) -> list:
    """`[a, "b c", [[Link]]]` -> ['a', 'b c', '[[Link]]']. Raises ValueError."""
    s = raw.strip()
    if not (s.startswith("[") and s.endswith("]")):
        raise ValueError("unterminated list")
    items, buf, depth, quote = [], "", 0, None
    for ch in s[1:-1]:
        if quote:
            buf += ch
            if ch == quote:
                quote = None
            continue
        if ch in "\"'" and not buf.strip():
            quote = ch
        elif ch == "[":
            depth += 1
        elif ch == "]":
            depth -= 1
            if depth < 0:
                raise ValueError("unbalanced brackets")
        elif ch == "," and depth == 0:
            items.append(buf)
            buf = ""
            continue
        buf += ch
    if quote or depth:
        raise ValueError("unbalanced quotes or brackets")
    items.append(buf)
    return [unquote(x) for x in items if x.strip()]


def parse_scalar(raw: str) -> str:
    raw = raw.strip()
    if raw[:1] in "\"'":
        return unquote(raw)
    return re.split(r"\s+#", raw, maxsplit=1)[0].strip()


def parse_frontmatter(block: str):
    """The restricted YAML a note's frontmatter may use: `key: scalar`, `key: [flow, list]`
    and `key:` followed by `- item` lines. Returns ([(key, value)], [error])."""
    fields, errors, last = [], [], None
    for n, line in enumerate(block.split("\n"), 2):
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        m = FM_KEY.match(line)
        if m:
            key, raw = m.group(1), m.group(2) or ""
            if raw.startswith("["):
                try:
                    value = parse_flow_list(raw)
                except ValueError as e:
                    errors.append(f"line {n}: {key}: {e}")
                    value = []
            else:
                value = parse_scalar(raw) if raw else None  # None: a bare `key:`, items may follow
            last = [key, value]
            fields.append(last)
            continue
        m = FM_ITEM.match(line)
        if m and last is not None and (last[1] is None or isinstance(last[1], list)) and not _flow(last):
            last[1] = (last[1] or []) + [parse_scalar(m.group(1) or "")]
            last.append("block")
            continue
        errors.append(f"line {n}: unsupported frontmatter syntax: {line.strip()}")
    return [(f[0], "" if f[1] is None else f[1]) for f in fields], errors


def _flow(entry) -> bool:
    """A `key: [..]` entry, which `- item` lines must not extend."""
    return isinstance(entry[1], list) and "block" not in entry[2:]


def mask_code(line: str) -> str:
    """The line with inline code spans blanked, so nothing inside them counts."""
    return INLINE_CODE.sub(lambda m: MASK * len(m.group(0)), line)


class Doc:
    """One Markdown file: its frontmatter span, prose lines and link occurrences."""

    def __init__(self, rel: str, text: str):
        self.rel = rel
        self.name = os.path.basename(rel)[:-3]
        self.text = text
        lines = text.split("\n")
        m = FRONTMATTER.match(text)
        self.frontmatter = (m.group(1) or "") if m else None
        fm_end = m.group(0).count("\n") if m else 0
        if m and not m.group(0).endswith("\n"):
            fm_end += 1
        self.masked = []  # (lineno, masked line, is_prose) for every line outside fenced code
        fence = None
        for n, line in enumerate(lines, 1):
            if n > fm_end:
                f = FENCE.match(line)
                if f:
                    tok = f.group(1)
                    if fence is None:
                        fence = tok
                        continue
                    if tok[0] == fence[0] and len(tok) >= len(fence) and not f.group(2).strip():
                        fence = None
                        continue
                if fence is not None:
                    continue
            self.masked.append((n, mask_code(line), n > fm_end))
        self.links = []  # (lineno, embed, target, anchor or None)
        self.mdlinks = []  # raw URL-ish targets of [text](target)
        for n, line, _ in self.masked:
            for mm in WIKILINK.finditer(line):
                target, anchor = split_link(mm.group(2))
                self.links.append((n, mm.group(1) == "!", target, anchor))
            for mm in MDLINK.finditer(line):
                self.mdlinks.append(mm.group(1))
        self.headings = set()
        self.blocks = set()
        for _, line, prose in self.masked:
            if not prose:
                continue
            h = HEADING.match(line)
            if h:
                self.headings.add(norm_heading(h.group(2)))
            b = BLOCK_ID.search(line)
            if b:
                self.blocks.add(b.group(1).lower())


def split_link(raw: str):
    """`Note#Heading|alias` -> ('Note', 'Heading'); an escaped table pipe counts as a pipe."""
    target = raw.replace("\\|", "|").split("|", 1)[0].replace("\\", "")
    target, sep, anchor = target.partition("#")
    return nfc(target.strip()), (anchor.strip() if sep else None)


def norm_heading(s: str) -> str:
    # Obsidian drops the characters a link can't carry (# ^ [ ] | and :) when it
    # builds a heading link, and matches headings case-insensitively; normalise
    # both sides the same way.
    s = re.sub(r"[#^\[\]|:\\%*`]", " ", nfc(s))
    return " ".join(s.split()).lower()


# --- the vault ----------------------------------------------------------------

class Vault:
    def __init__(self, root: str, cfg: dict):
        self.root = os.path.abspath(root)
        self.cfg = cfg
        self.real = {}  # rel (NFC, '/') -> path on disk
        for base, dirs, names in os.walk(self.root):
            dirs[:] = sorted(d for d in dirs if not d.startswith("."))
            for n in sorted(names):
                if n.startswith("."):
                    continue
                path = os.path.join(base, n)
                rel = nfc(os.path.relpath(path, self.root).replace(os.sep, "/"))
                if not matches(rel, cfg["ignore"]):
                    self.real[rel] = path
        self.files = sorted(self.real)
        self.markdown = [r for r in self.files if r.lower().endswith(".md")]
        # Another tool's files: links to and from them count, but they are not checked.
        self.external = {r for r in self.files if matches(r, cfg["external"])}
        unchecked = self.external | set(cfg["exempt_files"])
        self.notes = [r for r in self.markdown if r not in unchecked]
        self.attachments = [r for r in self.files if not r.lower().endswith(".md") and r not in self.external]
        self.docs = {}
        for rel in self.markdown:
            with open(self.real[rel], encoding="utf-8", errors="replace") as fh:
                self.docs[rel] = Doc(rel, nfc(fh.read().replace("\r\n", "\n")))
        self.meta = {}  # note -> {field: value}
        self.fm_problems = defaultdict(list)
        for rel in self.notes:
            doc = self.docs[rel]
            if doc.frontmatter is None:
                continue
            fields, errors = parse_frontmatter(doc.frontmatter)
            self.meta[rel] = fields
            self.fm_problems[rel].extend(errors)
        self._index()

    def in_inbox(self, rel: str) -> bool:
        box = self.cfg["inbox"]
        return bool(box) and rel.startswith(box + "/")

    def _index(self):
        self.by_name = defaultdict(list)
        self.by_alias = defaultdict(list)
        self.by_file = defaultdict(list)
        for rel in self.markdown:
            self.by_name[self.docs[rel].name.lower()].append(rel)
        for rel in self.files:
            self.by_file[os.path.basename(rel).lower()].append(rel)
        for rel, fields in self.meta.items():
            for key, value in fields:
                if key == "aliases":
                    for a in (value if isinstance(value, list) else [value]):
                        if a.strip():
                            self.by_alias[a.strip().lower()].append(rel)

    def resolve(self, target: str) -> list:
        """Every file a wikilink target can mean: a note by name or path, an alias, or any
        file by its name (an attachment). The vault's own files win over external ones, so
        an external file is returned only when nothing else matches. Empty when it resolves
        to nothing."""
        t = target.strip().lower()
        if not t:
            return []
        if "/" in t:
            p = t.lstrip("/")
            hits = [r for r in self.files
                    if r.lower() in (p, p + ".md") or r.lower().endswith(("/" + p, "/" + p + ".md"))]
            # A full path names one external file, even when it is also the tail of another's.
            return (self._own(hits) or [r for r in hits if r.lower() in (p, p + ".md")] or hits)
        name = t[:-3] if t.endswith(".md") else t
        named, filed = self.by_name.get(name, []), self.by_file.get(t, [])
        return self._own(named) or self.by_alias.get(t) or self._own(filed) or named or filed

    def _own(self, rels: list) -> list:
        return [r for r in rels if r not in self.external]

    def resolve_md_link(self, src: str, url: str) -> list:
        if re.match(r"^[A-Za-z][\w+.-]*:", url) or url.startswith("#"):
            return []
        path = nfc(urllib.parse.unquote(url.split("#", 1)[0]))
        here = os.path.dirname(src)
        out = []
        for cand in (os.path.normpath(os.path.join(here, path)), os.path.normpath(path.lstrip("/"))):
            cand = cand.replace(os.sep, "/")
            if cand in self.real:
                out.append(cand)
        return out


# --- checks -------------------------------------------------------------------

def run_checks(vault: Vault, today: str | None = None) -> list:
    """Every problem as {check, severity, path, line, message}, in report order."""
    cfg = vault.cfg
    today = today or datetime.date.today().isoformat()
    problems = []

    def add(check, path, message, line=None):
        sev = cfg["checks"][check]
        if sev != "off":
            problems.append({"check": check, "severity": sev, "path": path, "line": line,
                             "message": message})

    fields_want = cfg["fields"]

    # frontmatter
    for rel in vault.notes:
        if vault.in_inbox(rel):
            continue
        doc = vault.docs[rel]
        if doc.frontmatter is None:
            add("frontmatter", rel, "missing YAML frontmatter (the note must start with a --- block)")
            continue
        for err in vault.fm_problems[rel]:
            add("frontmatter", rel, err)
        fields = vault.meta[rel]
        keys = [k for k, _ in fields]
        dupes = sorted({k for k in keys if keys.count(k) > 1})
        if dupes:
            add("frontmatter", rel, f"field(s) given twice: {', '.join(dupes)}")
        extra = [k for k in dict.fromkeys(keys) if k not in fields_want]
        missing = [k for k in fields_want if k not in keys]
        if extra:
            add("frontmatter", rel, f"unexpected field(s): {', '.join(extra)}")
        if missing:
            add("frontmatter", rel, f"missing field(s): {', '.join(missing)}")
        if not extra and not missing and not dupes and keys != fields_want:
            add("frontmatter", rel, f"fields out of order: want {', '.join(fields_want)}")
        d = dict(fields)
        dates = {}
        for key in ("created", "updated"):
            if key not in d or key not in fields_want:
                continue
            val = d[key]
            ok = isinstance(val, str) and DATE.match(val)
            if ok:
                try:
                    datetime.date.fromisoformat(val)
                except ValueError:
                    ok = False
            if not ok:
                add("frontmatter", rel, f"{key} is not a YYYY-MM-DD date: {val!r}")
                continue
            dates[key] = val
            if val > today:
                add("frontmatter", rel, f"{key} ({val}) is in the future (today is {today})")
        if len(dates) == 2 and dates["updated"] < dates["created"]:
            add("frontmatter", rel, f"updated ({dates['updated']}) precedes created ({dates['created']})")
        for key, allowed in (("status", cfg["statuses"]), ("type", cfg["types"])):
            if key in d and key in fields_want and allowed and d[key] not in allowed:
                add("frontmatter", rel, f"{key} {d[key]!r} is not one of: {', '.join(allowed)}")

    # duplicates
    ok_dupes = {n.lower() for n in cfg["duplicate_ok"]}
    by_name = defaultdict(list)
    for rel in vault.notes:
        by_name[vault.docs[rel].name.lower()].append(rel)
    for name, rels in sorted(by_name.items()):
        if len(rels) > 1 and name not in ok_dupes:
            add("duplicates", rels[0],
                f"basename '{vault.docs[rels[0]].name}' is used by {len(rels)} notes: {', '.join(rels)}")

    # wikilinks, attachments, anchors
    for rel in vault.notes:
        doc = vault.docs[rel]
        for n, _embed, target, anchor in doc.links:
            if target:
                hits = vault.resolve(target)
                kind = "attachments" if EXTENSION.search(target) and not target.lower().endswith(".md") else "wikilinks"
                if not hits:
                    add(kind, rel, f"[[{target}]] resolves to nothing", n)
                    continue
                if len(hits) > 1 and hits[0] in vault.external:
                    shown = ", ".join(hits[:3]) + (", …" if len(hits) > 3 else "")
                    add(kind, rel, f"[[{target}]] is ambiguous: {len(hits)} external files ({shown}); "
                                   "link by full path", n)
                    continue
                dest = hits[0]
            else:
                dest = rel
            if anchor is None or not dest.lower().endswith(".md"):
                continue
            tdoc = vault.docs[dest]
            for seg in anchor.split("#"):
                seg = seg.strip()
                if not seg:
                    continue
                if seg.startswith("^"):
                    if seg[1:].lower() not in tdoc.blocks:
                        add("anchors", rel, f"[[{target}#{anchor}]]: no block ^{seg[1:]} in {dest}", n)
                        break
                elif norm_heading(seg) not in tdoc.headings:
                    add("anchors", rel, f"[[{target}#{anchor}]]: no heading '{seg}' in {dest}", n)
                    break

    # index coverage
    for ix in cfg["indexes"]:
        ipath, covers = ix["path"], ix["covers"]
        if ipath not in vault.docs:
            add("index", ipath, "index file is missing")
            continue
        linked = set()
        for _, _, target, _ in vault.docs[ipath].links:
            linked.update(vault.resolve(target))
        for rel in vault.notes:
            if rel == ipath or vault.in_inbox(rel):
                continue
            if covers and not rel.startswith(covers + "/"):
                continue
            if rel not in linked:
                add("index", rel, f"not linked from {ipath}")

    # tables
    for rel in vault.notes:
        rows = [(n, line) for n, line, prose in vault.docs[rel].masked
                if prose and line.strip().startswith("|")]
        blocks = []
        for n, line in rows:
            if blocks and blocks[-1][-1][0] == n - 1:
                blocks[-1].append((n, line))
            else:
                blocks.append([(n, line)])
        for block in blocks:
            broken = set()
            for n, line in block:
                if ALIAS_PIPE.search(line):
                    add("tables", rel, "unescaped | in a wikilink inside a table: write [[Note\\|alias]]", n)
                    broken.add(n)
            if len(block) < 2:
                add("tables", rel, "table row with no separator row", block[0][0])
                continue
            sep = block[1][1].strip()
            if "-" not in sep or not SEPARATOR.fullmatch(sep):
                add("tables", rel, "missing or invalid separator row (the table's 2nd row)", block[1][0])
                continue
            want = len(table_cells(block[0][1]))
            for n, line in block:
                got = len(table_cells(line))
                if got != want and n not in broken:
                    add("tables", rel, f"{got} cells, the header has {want}", n)

    # orphan attachments
    referenced = set()
    for rel, doc in vault.docs.items():
        for _, _, target, _ in doc.links:
            referenced.update(vault.resolve(target))
        for url in doc.mdlinks:
            referenced.update(vault.resolve_md_link(rel, url))
    for rel in vault.attachments:
        if rel not in referenced and not vault.in_inbox(rel):
            add("orphan-attachments", rel, "no note links to or embeds it")

    order = {c: i for i, c in enumerate(CHECKS)}
    problems.sort(key=lambda p: (order[p["check"]], p["path"], p["line"] or 0))
    return problems


def table_cells(line: str) -> list:
    """A table row split on its real column separators: an escaped pipe, or one in inline
    code (already masked), is a literal character."""
    s = line.strip().replace("\\|", MASK)
    if s.startswith("|"):
        s = s[1:]
    if s.endswith("|"):
        s = s[:-1]
    return s.split("|")


def find_vault(path: str) -> str | None:
    """The nearest folder at or above path that holds .vault.json."""
    d = os.path.abspath(path)
    while True:
        if os.path.isfile(os.path.join(d, CONFIG_NAME)):
            return d
        parent = os.path.dirname(d)
        if parent == d:
            return None
        d = parent
