#!/usr/bin/env python3
"""Build assets/confusables/lexkite.json (易混词 practice groups) from the
Lexkite open dataset (82 groups, CC BY 4.0).

Input: wordlists/01_confusing_words/lexkite_confused_words.csv
  (https://github.com/lexkiteapp/confused-words-dataset, Lexkite Editorial
  Team, CC BY 4.0 — credit: Lexkite Editorial Team (2026), Commonly confused
  English words: an open dataset. https://lexkite.com/en/research/confused-words/)
Chinese meanings/phonetics come from ECDICT lite (as in build_confusables.py)
and example translations from the Tatoeba index when the English sentence
matches exactly; the fill-in quiz is derived from the dataset's
typical_mistake/correction pair when a group word can be blanked in the
correction sentence. Groups duplicating an earlier set (starter/languagetool)
are dropped by the app loader's word-set dedupe, so only new groups add data.
"""

from __future__ import annotations

import csv
import json
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from build_confusables import (  # noqa: E402
    CEFR_ORDER,
    EXAM_TAGS,
    first_pos_and_meaning,
    load_ecdict,
    load_extras,
    load_tatoeba,
)

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "wordlists" / "01_confusing_words" / "lexkite_confused_words.csv"
OUT_FILE = ROOT / "assets" / "confusables" / "lexkite.json"

POS_MAP = {
    "v": "v.",
    "n": "n.",
    "adj": "adj.",
    "adv": "adv.",
    "prep": "prep.",
    "det": "det.",
    "conj": "conj.",
    "pron": "pron.",
    "modal + be": "modal + be",
    "contraction": "contraction",
    "phrase": "phrase",
}


def split_parts(text: str, sep: str) -> list[str]:
    return [p.strip() for p in (text or "").split(sep)]


def blank_quiz(
    words: list[str], correction: str, explanation: str
) -> dict | None:
    for w in words:
        m = re.search(r"\b" + re.escape(w) + r"\b", correction, re.IGNORECASE)
        if m:
            return {
                "sentence": correction[: m.start()] + "___" + correction[m.end() :],
                "answer": w,
                "explanationZh": explanation,
            }
    return None


def main() -> int:
    ecdict = load_ecdict()
    extras = load_extras()
    zh_by_en: dict[str, str] = {}
    for en, zh in load_tatoeba():
        zh_by_en.setdefault(en.strip(), zh.strip())

    groups: list[dict] = []
    skipped = 0
    with SOURCE.open("r", encoding="utf-8", newline="") as f:
        rows = list(csv.DictReader(f))

    for row in rows:
        words = split_parts(row.get("words", ""), " / ")
        if len(words) < 2:
            skipped += 1
            continue
        poses_lex = split_parts(row.get("parts_of_speech", ""), " / ")
        defs = split_parts(row.get("definitions", ""), " | ")
        examples = split_parts(row.get("example", ""), " | ")

        word_items: list[dict] = []
        notes: list[str] = []
        for i, w in enumerate(words):
            entry = ecdict.get(w.lower())
            ec_pos, meaning_zh = (
                first_pos_and_meaning(entry.translation) if entry else ("", "")
            )
            pos_lex = poses_lex[i] if i < len(poses_lex) else ""
            pos = POS_MAP.get(pos_lex, ec_pos)
            definition = defs[i] if i < len(defs) else ""
            # Lexkite definitions are prefixed with "word: ".
            if definition.lower().startswith(w.lower() + ":"):
                definition = definition[len(w) + 1 :].strip()
            example = examples[i] if i < len(examples) else ""
            item: dict = {"word": w, "pos": pos}
            if entry and entry.phonetic.strip("."):
                item["phonetic"] = f"/{entry.phonetic.strip('.')}/"
            item["meaningZh"] = meaning_zh
            item["example"] = example
            item["exampleZh"] = zh_by_en.get(example, "")
            word_items.append(item)

            head_parts = [w]
            if pos:
                head_parts[0] = f"{w}（{pos}）"
            head = f"{head_parts[0]}：{meaning_zh}" if meaning_zh else head_parts[0]
            notes.append(f"{head} — {definition}" if definition else head)

        mistake_note = (row.get("mistake_note") or "").strip()
        if mistake_note:
            notes.append(f"注意：{mistake_note}")

        correction = (row.get("correction") or "").strip()
        typical = (row.get("typical_mistake") or "").strip()
        explanation = mistake_note or (
            f"常见错误「{typical}」应为「{correction}」。" if correction else ""
        )
        quiz = blank_quiz(words, correction, explanation) if correction else None

        tags = ["易混词", "Lexkite"]
        levels = [
            extras[w.lower()].cefr
            for w in words
            if w.lower() in extras and extras[w.lower()].cefr in CEFR_ORDER
        ]
        if levels:
            tags.append(max(levels, key=lambda lv: CEFR_ORDER[lv]))
        entries = [ecdict[w.lower()] for w in words if w.lower() in ecdict]
        if entries:
            for code, label in EXAM_TAGS:
                if all(code in e.tags for e in entries):
                    tags.append(label)

        groups.append(
            {
                "id": (row.get("id") or "").strip(),
                "words": word_items,
                "note": notes,
                "tip": (row.get("memory_tip") or "").strip(),
                "quizzes": [quiz] if quiz else [],
                "tags": tags,
            }
        )

    groups.sort(key=lambda g: g["id"])
    OUT_FILE.parent.mkdir(parents=True, exist_ok=True)
    payload = {"source": "lexkite", "groups": groups}
    with OUT_FILE.open("w", encoding="utf-8", newline="\n") as f:
        json.dump(payload, f, ensure_ascii=False, indent=1)
        f.write("\n")

    print(f"rows: {len(rows)}, groups: {len(groups)}, skipped: {skipped}")
    print(f"with quiz: {sum(1 for g in groups if g['quizzes'])}")
    print(f"file size: {OUT_FILE.stat().st_size} bytes")
    print(f"output: {OUT_FILE}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
