#!/usr/bin/env python3
"""Add or replace one release in docs/changelog.json (newest first).

Usage: update_changelog.py <changelog.json> <version> <build> <date YYYY-MM-DD> [notes-file]

The notes are the release notes Markdown, read as UTF-8 with trailing
whitespace removed; an empty or missing notes file gives "- 常规更新", the same
default as latest.json. An entry with the same version is replaced. The
list is written back sorted by build number, newest first.
"""
import json
import os
import re
import sys

DEFAULT_NOTES = "- 常规更新"


def main(argv):
    if len(argv) not in (5, 6):
        sys.exit("usage: update_changelog.py <changelog.json> <version> <build> <date> [notes-file]")
    path, version, build, date = argv[1:5]
    notes_file = argv[5] if len(argv) == 6 else ""
    if not re.fullmatch(r"\d+\.\d+\.\d+", version):
        sys.exit(f"version must be X.Y.Z, got {version!r}")
    if not build.isdigit():
        sys.exit(f"build must be a number, got {build!r}")
    if not re.fullmatch(r"\d{4}-\d{2}-\d{2}", date):
        sys.exit(f"date must be YYYY-MM-DD, got {date!r}")

    notes = DEFAULT_NOTES
    if notes_file and os.path.exists(notes_file):
        with open(notes_file, encoding="utf-8") as f:
            notes = f.read().rstrip() or DEFAULT_NOTES

    entries = []
    if os.path.exists(path):
        with open(path, encoding="utf-8") as f:
            entries = json.load(f)
        if not isinstance(entries, list):
            sys.exit(f"{path} is not a JSON array")

    entry = {"version": version, "build": int(build), "date": date, "notes": notes}
    entries = [e for e in entries if e.get("version") != version]
    entries.append(entry)
    entries.sort(key=lambda e: int(e["build"]), reverse=True)

    with open(path, "w", encoding="utf-8", newline="\n") as f:
        json.dump(entries, f, ensure_ascii=False, indent=2)
        f.write("\n")


if __name__ == "__main__":
    main(sys.argv)
