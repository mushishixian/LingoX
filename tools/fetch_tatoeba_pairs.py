#!/usr/bin/env python3
"""Build Tatoeba bilingual example pairs (en-zh) for the offline dictionary.

Sources:
- Tatoeba sentences (cmn + eng) + cross-links via --src DIR, or downloaded
  fresh into a temp dir when --src is omitted.
- Existing wordlists/06_bilingual_examples/cmn.txt (en TAB zh TAB attribution).

Output: wordlists/06_bilingual_examples/tatoeba_cmn_eng.tsv (en TAB zh, UTF-8, LF).
"""

from __future__ import annotations

import argparse
import bz2
import sys
import tempfile
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "wordlists" / "06_bilingual_examples" / "tatoeba_cmn_eng.tsv"
CMN_TXT = ROOT / "wordlists" / "06_bilingual_examples" / "cmn.txt"

SOURCE_FILES = {
    "cmn_sentences.tsv.bz2": (
        "https://downloads.tatoeba.org/exports/per_language/cmn/cmn_sentences.tsv.bz2"
    ),
    "eng_sentences.tsv.bz2": (
        "https://downloads.tatoeba.org/exports/per_language/eng/eng_sentences.tsv.bz2"
    ),
    "cmn-eng_links.tsv.bz2": (
        "https://downloads.tatoeba.org/exports/per_language/cmn/cmn-eng_links.tsv.bz2"
    ),
}
SOURCE_TSV_NAMES = ("cmn_sentences.tsv", "eng_sentences.tsv", "cmn-eng_links.tsv")


def get_source_dir(src: str | None) -> Path:
    """Return the dir holding the three source .tsv files."""
    if src is not None:
        d = Path(src)
    else:
        tmp = Path(tempfile.mkdtemp(prefix="tatoeba_"))
        for fname, url in SOURCE_FILES.items():
            dest = tmp / fname
            urllib.request.urlretrieve(url, dest)
            tsv = tmp / fname.replace(".bz2", ".tsv")
            tsv.write_bytes(bz2.decompress(dest.read_bytes()))
        return tmp
    missing = [n for n in SOURCE_TSV_NAMES if not (Path(src) / n).is_file()]
    if missing:
        sys.exit(f"Error: --src directory {src} is missing required files: {', '.join(missing)}")
    return Path(src)


def load_cmn_texts(path: Path) -> dict[str, str]:
    """id -> Chinese text from cmn_sentences.tsv (id TAB lang TAB text)."""
    texts: dict[str, str] = {}
    with path.open("r", encoding="utf-8") as f:
        for raw in f:
            parts = raw.rstrip("\r\n").split("\t", 2)
            if len(parts) < 3:
                continue
            cid, lang, text = parts[0].strip(), parts[1].strip(), parts[2]
            if lang == "cmn" and cid and text.strip():
                texts[cid] = text
    return texts


def load_eng_texts(path: Path, needed_ids: set[str]) -> dict[str, str]:
    """Stream eng_sentences.tsv keeping only the needed ids (id TAB lang TAB text)."""
    texts: dict[str, str] = {}
    with path.open("r", encoding="utf-8") as f:
        for raw in f:
            parts = raw.rstrip("\r\n").split("\t", 2)
            if len(parts) < 3:
                continue
            eid, lang, text = parts[0].strip(), parts[1].strip(), parts[2]
            if eid in needed_ids and lang == "eng" and eid not in texts and text.strip():
                texts[eid] = text
    return texts


def collect_pairs(src: Path) -> list[tuple[str, str]]:
    """Return list of (en, zh) raw pairs from links + cmn.txt."""
    cmn_texts = load_cmn_texts(src / "cmn_sentences.tsv")

    links: list[tuple[str, str]] = []
    needed_eng: set[str] = set()
    with (src / "cmn-eng_links.tsv").open("r", encoding="utf-8") as f:
        for raw in f:
            parts = raw.rstrip("\r\n").split("\t")
            if len(parts) < 2:
                continue
            cmn_id, eng_id = parts[0].strip(), parts[1].strip()
            if cmn_id in cmn_texts and eng_id:
                needed_eng.add(eng_id)
                links.append((eng_id, cmn_id))

    eng_texts = load_eng_texts(src / "eng_sentences.tsv", needed_eng)

    pairs: list[tuple[str, str]] = []
    for eng_id, cmn_id in links:
        if eng_id in eng_texts and cmn_id in cmn_texts:
            pairs.append((eng_texts[eng_id], cmn_texts[cmn_id]))

    if CMN_TXT.is_file():
        with CMN_TXT.open("r", encoding="utf-8") as f:
            for raw in f:
                parts = raw.rstrip("\r\n").split("\t")
                if len(parts) < 2:
                    continue
                en = parts[0].strip()
                zh = parts[1].strip()
                if en and zh:
                    pairs.append((en, zh))

    return pairs


def dedupe_sort(pairs: list[tuple[str, str]]) -> list[tuple[str, str]]:
    unique: set[tuple[str, str]] = set()
    for en, zh in pairs:
        en_s = en.strip()
        zh_s = zh.strip()
        if not en_s or not zh_s:
            continue
        unique.add((en_s, zh_s))
    return sorted(unique, key=lambda p: (p[0], p[1]))


def main() -> None:
    try:
        from opencc import OpenCC
    except ImportError:
        sys.exit(
            "Error: opencc is required for Simplified Chinese conversion. "
            "Install it with: pip install opencc-python-reimplemented "
            "(inside a venv, e.g. python3 -m venv .venv && .venv/bin/pip install opencc-python-reimplemented)"
        )

    parser = argparse.ArgumentParser(
        description="Build en-zh bilingual example pairs from Tatoeba data."
    )
    parser.add_argument(
        "--src",
        default=None,
        help="Directory holding cmn_sentences.tsv, eng_sentences.tsv, cmn-eng_links.tsv",
    )
    args = parser.parse_args()

    src = get_source_dir(args.src)
    pairs = collect_pairs(src)
    cc = OpenCC("t2s")
    simplified = {(en, cc.convert(zh)) for (en, zh) in pairs}
    final = dedupe_sort(list(simplified))

    OUT.parent.mkdir(parents=True, exist_ok=True)
    with OUT.open("w", encoding="utf-8", newline="\n") as f:
        for en, zh in final:
            f.write(f"{en}\t{zh}\n")
    print(f"Wrote {len(final)} pairs to {OUT}")


if __name__ == "__main__":
    main()
