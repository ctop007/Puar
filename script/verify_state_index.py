#!/usr/bin/env python3
"""Cross-check the native delivery documents against the design gallery and write a local evidence index."""

import argparse
import hashlib
import json
import re
import subprocess
import sys
import tempfile
from collections import Counter
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import unquote, urlsplit
from xml.etree import ElementTree

ROOT = Path(__file__).resolve().parents[1]
SOURCE = Path("design/gallery/states.js")
GALLERY = Path("design/gallery/index.html")
BOARD_DIR = Path("design/boards/spec")
COVERAGE = Path("docs/08-state-coverage.md")
DOCUMENTS = (Path("docs/06-native-delivery.md"), Path("docs/07-native-verification.md"), COVERAGE)
OUTPUT = Path("dist/verification/release/state-index.json")
EXPECTED = {"groups": 11, "states": 116, "coverageRows": 116, "finalBoards": 232,
            "lightBoards": 116, "darkBoards": 116, "D07States": 15, "D07FinalBoards": 30}
SECTION = re.compile(r"^## (D\d\d) · (.+?)\s*$")
ROW = re.compile(r"^\| \[(D\d\d-\d\d) (.+?)\]\(([^)]+)\) \| (.+?) \|\s*$")
LINK = re.compile(r"\[([^\]]+)\]\(")


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def read_catalog():
    # The gallery publishes its catalogue as a browser global. Evaluate only this checked-in data file.
    script = """const fs = require('node:fs'), vm = require('node:vm');
const context = {window: {}};
vm.runInNewContext(fs.readFileSync(process.argv[1], 'utf8'), context);
process.stdout.write(JSON.stringify(context.window.SH));"""
    process = subprocess.run(["node", "-e", script, str(SOURCE)], cwd=ROOT, capture_output=True, text=True)
    if process.returncode:
        raise ValueError(process.stderr.strip()[-1500:])
    groups, titles = {}, {}
    for group, name, _, _, _, entries in json.loads(process.stdout):
        prefix = f"D{group}"
        if prefix in groups or not re.fullmatch(r"D\d{2}", prefix):
            raise ValueError(f"重复或无效的设计组编号 {prefix}")
        groups[prefix] = name
        for index, (title, _, _) in enumerate(entries, 1):
            titles[f"{prefix}-{index:02}"] = title
    return groups, titles


def coverage_rows(text, groups, expected_ids, issues):
    rows, sections = {}, []
    current = None
    for number, line in enumerate(text.splitlines(), 1):
        section = SECTION.match(line)
        if section:
            current, name = section.groups()
            sections.append(current)
            if groups.get(current) != name:
                issues.append({"scope": "sectionName", "line": number, "observed": name, "expected": groups.get(current)})
        row = ROW.match(line)
        if row:
            key, title, target, evidence = row.groups()
            if key in rows:
                issues.append({"scope": "duplicateRow", "line": number, "id": key})
            if current != key[:3] or not evidence.strip():
                issues.append({"scope": "coverageEntry", "line": number, "id": key})
            rows[key] = (title, target, number)
    if sections != list(groups):
        issues.append({"scope": "groupOrderOrMembership", "expected": list(groups), "observed": sections})
    if list(rows) != list(expected_ids):
        issues.append({"scope": "rowOrderOrMembership", "missing": sorted(expected_ids.keys() - rows.keys()),
                       "extra": sorted(rows.keys() - expected_ids.keys()), "observedOrder": list(rows)})
    return rows


def state_records(titles, rows, issues):
    records, paths, seen_hashes, themes = [], set(), set(), Counter()
    for key, title in titles.items():
        name, href, line = rows.get(key, (None, None, None))
        if (name, href) != (title, f"../{GALLERY}#{key}"):
            issues.append({"scope": "titleOrDestination", "id": key, "expectedTitle": title,
                           "observedTitle": name, "observedHref": href})
        boards = {}
        for suffix in ("", "-alt"):
            path = BOARD_DIR / f"{key}{suffix}.svg"
            paths.add(path)
            board = {"path": str(path)}
            theme = "alternate" if suffix else "primary"
            try:
                data = (ROOT / path).read_bytes()
                digest = sha256(data)
                board["sha256"] = digest
                if digest in seen_hashes:
                    issues.append({"scope": "identicalBoardBytes", "path": str(path)})
                seen_hashes.add(digest)
                description = ElementTree.fromstring(data).findtext("{http://www.w3.org/2000/svg}desc", "")
                theme = {"亮色": "light", "深色": "dark"}[description[:2]]
                if theme in boards:
                    raise ValueError(f"{key} 两张画板使用相同主题 {theme}")
                themes[theme] += 1
            except (OSError, ElementTree.ParseError, KeyError, ValueError) as error:
                issues.append({"scope": "board", "path": str(path), "diagnostic": str(error)})
            boards[theme] = board
        records.append({"id": key, "title": title, "coverageLine": line, "galleryHash": key, "boards": boards})
    actual = {path.relative_to(ROOT) for path in (ROOT / BOARD_DIR).glob("*.svg")}
    if actual - paths:
        issues.append({"scope": "unexpectedFinalBoards", "paths": sorted(str(path) for path in actual - paths)})
    return records, len(actual), themes


def inline_links(line):
    """Read the inline links used by the delivery documents, including balanced parentheses in paths."""
    start = 0
    while match := LINK.search(line, start):
        depth, end = 1, match.end()
        while end < len(line) and depth:
            char = line[end]
            if char == "(":
                depth += 1
            elif char == ")":
                depth -= 1
            end += 1
        target = line[match.end():end - 1] if not depth else line[match.end():]
        yield match[1], target, not depth
        start = end


def check_link(document, target, titles):
    value = urlsplit(target.strip("<>"))
    if value.scheme or value.netloc:
        return "externalNotChecked", None
    try:
        file = (ROOT / document.parent / unquote(value.path)).resolve().relative_to(ROOT) if value.path else document
    except ValueError:
        return "outsideProject", None
    fragment = unquote(value.fragment)
    status = "valid"
    # The report is atomically created after validation, including on a clean first run.
    if file != OUTPUT and not (ROOT / file).is_file():
        status = "missing"
    elif fragment and (file != GALLERY or fragment not in titles):
        status = "unknownFragment"
    return status, (str(file), fragment)


def document_index(contents, titles, issues):
    documents, destinations = [], set()
    for path, data in contents.items():
        links = []
        fenced = False
        for number, line in enumerate(data.decode().splitlines(), 1):
            if line.lstrip().startswith("```"):
                fenced = not fenced
                continue
            if fenced:
                continue
            for label, target, complete in inline_links(line):
                status, destination = check_link(path, target, titles) if complete else ("malformed", None)
                if destination:
                    destinations.add(destination)
                links.append({"line": number, "label": label, "target": target, "status": status})
                if status != "valid":
                    issues.append({"scope": "documentationLink", "document": str(path), "line": number,
                                   "target": target, "status": status})
        documents.append({"path": str(path), "sha256": sha256(data), "linkCount": len(links), "links": links})
    return documents, destinations


def make_report():
    issues = []
    report = {"schemaVersion": 1, "checkedAt": datetime.now(timezone.utc).isoformat(),
              "scope": "静态图册编号、标题、顺序、主题 SVG、修订哈希与文档本地链接。未启动应用。",
              "source": str(SOURCE), "sourceSHA256": None, "counts": {}, "statesByGroup": {}, "documents": [],
              "states": [], "issues": issues}
    try:
        report["sourceSHA256"] = sha256((ROOT / SOURCE).read_bytes())
        groups, titles = read_catalog()
        contents = {}
        for path in DOCUMENTS:
            try:
                contents[path] = (ROOT / path).read_bytes()
            except OSError as error:
                issues.append({"scope": "document", "path": str(path), "diagnostic": str(error)})
        rows = coverage_rows(contents.get(COVERAGE, b"").decode(), groups, titles, issues)
        states, board_count, themes = state_records(titles, rows, issues)
        documents, destinations = document_index(contents, titles, issues)
        group_counts = Counter(key[:3] for key in titles)
        counts = {"groups": len(groups), "states": len(titles), "coverageRows": len(rows), "finalBoards": board_count,
                  "lightBoards": themes["light"], "darkBoards": themes["dark"], "D07States": group_counts["D07"],
                  "D07FinalBoards": sum(len(row["boards"]) for row in states if row["id"].startswith("D07-")),
                  "documentationLinkOccurrences": sum(doc["linkCount"] for doc in documents),
                  "uniqueDocumentationDestinationsIncludingFragments": len(destinations),
                  "uniqueDocumentationFiles": len({path for path, _ in destinations})}
        for field, expected in EXPECTED.items():
            if counts[field] != expected:
                issues.append({"scope": "expectedCount", "field": field, "expected": expected, "observed": counts[field]})
        report.update(counts=counts, statesByGroup=group_counts, documents=documents, states=states)
    except (OSError, ValueError, TypeError, KeyError) as error:
        issues.append({"scope": "inventory", "diagnostic": str(error)})

    # Existing verifier owns review hashes, SVG title/theme, PNG decoding, navigation and handoff checks.
    command = ["node", "design/tools/verify.mjs"]
    try:
        run = subprocess.run(command, cwd=ROOT, capture_output=True, text=True)
        code, output, diagnostic = run.returncode, run.stdout.strip().splitlines(), run.stderr.strip()[-3000:]
    except OSError as error:
        code, output, diagnostic = 127, [], str(error)
    report["galleryVerifier"] = {"command": " ".join(command), "exitCode": code, "output": output}
    if code:
        issues.append({"scope": "galleryVerifier", "diagnostic": diagnostic})
    report["passed"] = not issues
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=OUTPUT)
    options = parser.parse_args()
    report = make_report()
    path = ROOT / options.output
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=path.parent) as directory:
        temporary = Path(directory) / path.name
        temporary.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        temporary.replace(path)
    print(json.dumps({"passed": report["passed"], "counts": report["counts"], "issues": report["issues"],
                      "report": str(path)}, ensure_ascii=False))
    return 0 if report["passed"] else 1


if __name__ == "__main__":
    sys.exit(main())
