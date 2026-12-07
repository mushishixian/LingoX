#!/usr/bin/env python3
"""Build assets/confusables/languagetool.json (易混词 practice groups).

Inputs (all under the repo root):
- wordlists/01_confusing_words/confusion_sets.txt   curated LanguageTool pairs
- wordlists/01_confusing_words/word_definitions.txt  word<TAB>English definition
- assets/dict/ecdict_lite.tsv                        ECDICT (9 tab columns)
- assets/dict/ecdict_forms.tsv                       form<TAB>lemma<TAB>tag
- assets/dict/dict_extras.tsv                        11 columns; cefr=[2], example=[9] ("en||zh")
- wordlists/06_bilingual_examples/cmn.txt            Tatoeba en<TAB>zh<TAB>attribution

Output: assets/confusables/languagetool.json (UTF-8, LF). Schema is read by
lib/core/models/confusable_models.dart.
"""

from __future__ import annotations

import json
import re
import sys
from collections import Counter, defaultdict
from pathlib import Path
from typing import NamedTuple

ROOT = Path(__file__).resolve().parent.parent
WORDLISTS = ROOT / "wordlists"
DICT_DIR = ROOT / "assets" / "dict"

CONFUSION_FILE = WORDLISTS / "01_confusing_words" / "confusion_sets.txt"
DEFINITIONS_FILE = WORDLISTS / "01_confusing_words" / "word_definitions.txt"
ECDICT_LITE = DICT_DIR / "ecdict_lite.tsv"
ECDICT_FORMS = DICT_DIR / "ecdict_forms.tsv"
DICT_EXTRAS = DICT_DIR / "dict_extras.tsv"
TATOEBA = WORDLISTS / "06_bilingual_examples" / "cmn.txt"
OUT_FILE = ROOT / "assets" / "confusables" / "languagetool.json"

CEFR_ORDER = {"A1": 1, "A2": 2, "B1": 3, "B2": 4, "C1": 5, "C2": 6}
NO_CEFR = 99
EXAM_TAGS = [
    ("zk", "中考"),
    ("gk", "高考"),
    ("cet4", "四级"),
    ("cet6", "六级"),
    ("ky", "考研"),
    ("toefl", "TOEFL"),
    ("ielts", "IELTS"),
    ("gre", "GRE"),
]
POS_MAP = {"a.": "adj.", "ad.": "adv."}
POS_RE = re.compile(r"^([a-z]+\.)\s*")
DOMAIN_TAG_RE = re.compile(r"\[[^\]]*\]")
PROPER_ZH_RE = re.compile(r"\[(人名|地名|机构名|商标|缩写|缩略语)\]|缩写")
BAD_WORD_RE = re.compile(r"[0-9'’]")
# Word tokens: letters with optional internal apostrophe (so "effect's" != "effect").
WORD_TOKEN_RE = re.compile(r"[A-Za-z]+(?:['’][A-Za-z]+)*")
# Used only to count words in a sentence.
COUNT_TOKEN_RE = re.compile(r"[A-Za-z0-9]+(?:['’][A-Za-z]+)*")
SENSE_SEP = "\\n"  # ECDICT senses are separated by a literal backslash-n.

MEANING_MAX = 40
EXAMPLE_MIN_WORDS, EXAMPLE_MAX_WORDS = 5, 16
QUIZ_MIN_WORDS, QUIZ_MAX_WORDS = 4, 18
QUIZ_PER_WORD = 2


class Entry(NamedTuple):
    display: str
    phonetic: str
    translation: str
    tags: frozenset
    rank: int  # ECDICT frq; 0 = unknown


class Extra(NamedTuple):
    cefr: str
    example: str
    example_zh: str


class Sense(NamedTuple):
    pos: str
    meaning_zh: str
    definition: str


# Common traditional-only characters. A Tatoeba translation containing any of
# them is skipped (most English sentences also have a simplified translation).
TRADITIONAL_CHARS = set(
    "們個這來會說時對過還麼為從後發國學點樣現聽開關見問題長書車東買賣電話門錢讓認識覺讀"
    "寫幾愛氣頭臉體實應該經變邊遠親歡記謝請隻誰無與萬沒當給難習慣歲機場離開運動場鐘錶"
    "這裡哪裏輕重鬆緊華語語言總統彈們嗎幫們準備隊員區塊團結險級條歷蘭農廠廣義烏龜鳥魚"
    "飛馬雞鴨貓狗們網絡腦藥醫院護觀衆眾劇樂團戲紅綠藍黃黑顏色線紙筆筆記課試題絕對壞處"
    "願望夢費贏輸換錯誤處理節約興趣熱鬧靜聲響燈陽陰雲雪霧颱風壓寬窄邊緣產業層樓築礎張"
)

# Function words. A pair that contains one is usually a typing slip (the/they,
# if/of), not a learner confusion, so such pairs go to the end of the list.
FUNCTION_WORDS = set(
    """a an the and or but nor so yet if of in on at to for from by with about
    as into onto upon over under than then that this these those there their
    they them he him his she her hers it its we us our you your yours i me my
    mine be am is are was were been being do does did done have has had having
    will would shall should can could may might must not no nor off out up down
    who whom whose which what when where why how all any each both either
    neither some such own same too very just only also even ever never""".split()
)


def load_ecdict() -> dict[str, Entry]:
    entries: dict[str, Entry] = {}
    with ECDICT_LITE.open("r", encoding="utf-8") as f:
        for line in f:
            parts = line.rstrip("\r\n").split("\t")
            if len(parts) < 9:
                continue
            key = parts[0].strip().lower()
            if not key or key in entries:
                continue
            try:
                rank = int(parts[8])
            except ValueError:
                rank = 0
            entries[key] = Entry(
                display=parts[1].strip(),
                phonetic=parts[2].strip(),
                translation=parts[3].strip(),
                tags=frozenset(parts[4].split()),
                rank=max(rank, 0),
            )
    return entries


def load_forms() -> dict[str, set[str]]:
    forms: dict[str, set[str]] = defaultdict(set)
    with ECDICT_FORMS.open("r", encoding="utf-8") as f:
        for line in f:
            parts = line.rstrip("\r\n").split("\t")
            if len(parts) >= 2:
                form, lemma = parts[0].strip().lower(), parts[1].strip().lower()
                if form and lemma and form != lemma:
                    forms[form].add(lemma)
    return forms


def load_extras() -> dict[str, Extra]:
    extras: dict[str, Extra] = {}
    with DICT_EXTRAS.open("r", encoding="utf-8") as f:
        for line in f:
            parts = line.rstrip("\r\n").split("\t")
            if len(parts) < 10:
                continue
            key = parts[0].strip().lower()
            if not key:
                continue
            en, zh = "", ""
            if parts[9].strip():
                en, _, zh = parts[9].partition("||")
                en, zh = en.strip(), zh.strip()
            extras[key] = Extra(
                cefr=parts[2].strip().upper(), example=en, example_zh=zh
            )
    return extras


def load_definitions() -> dict[str, str]:
    defs: dict[str, str] = {}
    with DEFINITIONS_FILE.open("r", encoding="utf-8") as f:
        for raw in f:
            line = raw.strip()
            if not line or line.startswith("#") or "\t" not in line:
                continue
            w, d = line.split("\t", 1)
            d = " ".join(d.split()).strip().rstrip(";")
            if w.strip() and d:
                defs[w.strip().lower()] = d
    return defs


def load_tatoeba() -> list[tuple[str, str]]:
    sentences: list[tuple[str, str]] = []
    with TATOEBA.open("r", encoding="utf-8") as f:
        for raw in f:
            parts = raw.rstrip("\r\n").split("\t")
            if len(parts) < 2:
                continue
            en, zh = parts[0].strip(), parts[1].strip()
            # Tatoeba mixes traditional and simplified Chinese; keep simplified.
            if en and zh and not (set(zh) & TRADITIONAL_CHARS):
                sentences.append((en, zh))
    return sentences


def parse_confusion_pairs(stats: Counter) -> list[tuple[str, str]]:
    """Each source line is one pair; 'a -> b' and 'b -> a' are merged later."""
    pairs: list[tuple[str, str]] = []
    with CONFUSION_FILE.open("r", encoding="utf-8") as f:
        for raw in f:
            line = raw.split("#", 1)[0].strip()
            if not line:
                continue
            if "->" in line:
                left, rest = line.split("->", 1)
                right = rest.split(";", 1)[0]
                a, b = left, right
            else:
                parts = [p.strip() for p in line.split(";") if p.strip()]
                if len(parts) < 2:
                    stats["malformed line (skipped, not counted)"] += 1
                    continue
                a, b = parts[0], parts[1]
            pairs.append((a.strip().lower(), b.strip().lower()))
    return pairs


def parse_senses(translation: str) -> list[tuple[str, str]]:
    """Return [(pos, text_without_pos_prefix)] per ECDICT sense line."""
    out: list[tuple[str, str]] = []
    for raw in translation.split(SENSE_SEP):
        line = raw.strip()
        if not line:
            continue
        pos = ""
        m = POS_RE.match(line)
        if m:
            pos = POS_MAP.get(m.group(1), m.group(1))
            line = line[m.end():]
        out.append((pos, line.strip()))
    # Senses marked with a specialist field ([计], [医], ...) are jargon such
    # as "be: 后端，总线允许"; leave them out unless nothing else is left.
    general = [(pos, text) for pos, text in out if not text.startswith("[")]
    return general or out


def split_items(text: str) -> list[str]:
    text = DOMAIN_TAG_RE.sub("", text)
    return [p.strip() for p in re.split(r"[,，、;；]", text) if p.strip()]


def first_pos_and_meaning(translation: str) -> tuple[str, str]:
    """First pos found; meaning = first 2 senses, up to 2 items each, <= 40 chars."""
    pos = ""
    chunks: list[str] = []
    for sense_pos, text in parse_senses(translation):
        if not pos and sense_pos:
            pos = sense_pos
        if len(chunks) >= 2:
            continue
        items = split_items(text)
        if items:
            chunks.append("，".join(items[:2]))
    meaning = ""
    for chunk in chunks:
        candidate = chunk if not meaning else f"{meaning}；{chunk}"
        if len(candidate) > MEANING_MAX:
            break
        meaning = candidate
    if not meaning and chunks:
        meaning = chunks[0][:MEANING_MAX]
    return pos, meaning


def word_tokens(text: str) -> list[re.Match]:
    return list(WORD_TOKEN_RE.finditer(text))


def has_token(text: str, word: str) -> bool:
    return any(m.group(0).lower() == word for m in word_tokens(text))


def word_count(text: str) -> int:
    return len(COUNT_TOKEN_RE.findall(text))


def ends_naturally(text: str) -> bool:
    return bool(text) and text[-1] in ".!?"


def strip_zh_end(zh: str) -> str:
    return zh.rstrip("。！？!?.；;，, ")


def word_problem(
    word: str, ecdict: dict[str, Entry]
) -> str | None:
    """Return a drop reason for a single word, or None when it is usable."""
    if BAD_WORD_RE.search(word):
        return "digits or apostrophes"
    entry = ecdict.get(word)
    if entry is None or not entry.translation.strip():
        return "no ECDICT entry or Chinese translation"
    if entry.display[:1].isupper():
        return "proper noun or capitalized entry"
    if len(word) > 1 and entry.display.isupper():
        return "abbreviation"
    if PROPER_ZH_RE.search(entry.translation):
        return "proper noun or abbreviation (ECDICT tag)"
    return None


def pick_example(
    word: str,
    other: str,
    tatoeba: list[tuple[str, str]],
    index: dict[str, list[int]],
) -> tuple[str, str] | None:
    best: tuple[int, int, str, str] | None = None
    for i in index.get(word, []):
        en, zh = tatoeba[i]
        n = word_count(en)
        if not (EXAMPLE_MIN_WORDS <= n <= EXAMPLE_MAX_WORDS):
            continue
        if not ends_naturally(en) or not en[:1].isupper():
            continue
        if has_token(en, other) or not has_token(en, word):
            continue
        key = (n, len(en), en, zh)
        if best is None or key < best:
            best = key
    if best is None:
        return None
    return best[2], best[3]


def pick_quizzes(
    word: str,
    other: str,
    example_en: str,
    tatoeba: list[tuple[str, str]],
    index: dict[str, list[int]],
) -> list[tuple[str, str, str]]:
    """Return up to QUIZ_PER_WORD (blanked_sentence, zh, en_original) tuples."""
    cands: list[tuple[int, str, str, int, int]] = []
    for i in index.get(word, []):
        en, zh = tatoeba[i]
        if en == example_en:
            continue
        n = word_count(en)
        if not (QUIZ_MIN_WORDS <= n <= QUIZ_MAX_WORDS):
            continue
        if not ends_naturally(en) or has_token(en, other):
            continue
        spans = [m for m in word_tokens(en) if m.group(0).lower() == word]
        if len(spans) != 1:
            continue
        cands.append((abs(n - 9), en, zh, spans[0].start(), spans[0].end()))
    cands.sort()
    out: list[tuple[str, str, str]] = []
    for _, en, zh, s, e in cands[:QUIZ_PER_WORD]:
        blanked = en[:s] + "___" + en[e:]
        out.append((blanked, zh, en))
    return out


def build_group(
    a: str,
    b: str,
    ecdict: dict[str, Entry],
    extras: dict[str, Extra],
    defs: dict[str, str],
    tatoeba: list[tuple[str, str]],
    index: dict[str, list[int]],
) -> dict:
    w1, w2 = sorted([a, b])
    senses: dict[str, Sense] = {}
    examples: dict[str, tuple[str, str]] = {}
    for w, other in ((w1, w2), (w2, w1)):
        entry = ecdict[w]
        pos, meaning = first_pos_and_meaning(entry.translation)
        senses[w] = Sense(pos, meaning, defs.get(w, ""))
        ex = extras.get(w)
        if ex and ex.example and ex.example_zh:
            examples[w] = (ex.example, ex.example_zh)
        else:
            picked = pick_example(w, other, tatoeba, index)
            examples[w] = picked if picked else ("", "")

    words = []
    notes = []
    for w in (w1, w2):
        s = senses[w]
        phonetic = ecdict[w].phonetic.lstrip(".")
        item = {
            "word": w,
            "pos": s.pos,
            "phonetic": f"/{phonetic}/" if phonetic else None,
            "meaningZh": s.meaning_zh,
            "example": examples[w][0],
            "exampleZh": examples[w][1],
        }
        if item["phonetic"] is None:
            del item["phonetic"]
        words.append(item)
        head = f"{w}（{s.pos}）：{s.meaning_zh}" if s.pos else f"{w}：{s.meaning_zh}"
        notes.append(f"{head} — {s.definition}" if s.definition else head)

    quizzes = []
    for w, other in ((w1, w2), (w2, w1)):
        for blanked, zh, _ in pick_quizzes(
            w, other, examples[w][0], tatoeba, index
        ):
            zh_clean = strip_zh_end(zh)
            explanation = (
                f"句意：{zh_clean}。{w} 意为「{senses[w].meaning_zh}」，"
                f"{other} 意为「{senses[other].meaning_zh}」。"
            )
            quizzes.append(
                {"sentence": blanked, "answer": w, "explanationZh": explanation}
            )

    tags = ["易混词", "LanguageTool"]
    levels = [
        extras[w].cefr
        for w in (w1, w2)
        if w in extras and extras[w].cefr in CEFR_ORDER
    ]
    if levels:
        tags.append(max(levels, key=lambda lv: CEFR_ORDER[lv]))
    tags_1 = ecdict[w1].tags
    tags_2 = ecdict[w2].tags
    for code, label in EXAM_TAGS:
        if code in tags_1 and code in tags_2:
            tags.append(label)

    return {
        "id": f"{w1}-{w2}",
        "words": words,
        "note": notes,
        "tip": "",
        "quizzes": quizzes,
        "tags": tags,
    }


def sort_key(group: dict, ecdict: dict[str, Entry], extras: dict[str, Extra]) -> tuple:
    w1, w2 = group["id"].split("-", 1)
    inf = float("inf")
    ranks = [ecdict[w].rank or inf for w in (w1, w2)]
    levels = [
        CEFR_ORDER.get(extras[w].cefr, NO_CEFR) if w in extras else NO_CEFR
        for w in (w1, w2)
    ]
    has_function_word = any(w in FUNCTION_WORDS for w in (w1, w2))
    both_learner_words = all(lv != NO_CEFR for lv in levels)
    return (
        1 if has_function_word else 0,
        0 if group["quizzes"] else 1,
        0 if both_learner_words else 1,
        min(ranks),
        min(levels),
        group["id"],
    )


def main() -> int:
    stats: Counter = Counter()
    ecdict = load_ecdict()
    forms = load_forms()
    extras = load_extras()
    defs = load_definitions()
    tatoeba = load_tatoeba()

    index: dict[str, list[int]] = defaultdict(list)
    for i, (en, _) in enumerate(tatoeba):
        for tok in {m.group(0).lower() for m in word_tokens(en)}:
            index[tok].append(i)

    pairs = parse_confusion_pairs(stats)
    stats["pairs read"] = len(pairs)

    # Step 1: dedupe (symmetric and directional duplicates) and per-word checks.
    seen: set[tuple[str, str]] = set()
    valid: dict[tuple[str, str], None] = {}
    for a, b in pairs:
        if not a or not b or a == b:
            stats["dropped: identical or empty words"] += 1
            continue
        key = tuple(sorted((a, b)))
        if key in seen:
            stats["dropped: duplicate pair (incl. reversed)"] += 1
            continue
        seen.add(key)
        reason = word_problem(a, ecdict) or word_problem(b, ecdict)
        if reason:
            stats[f"dropped: {reason}"] += 1
            continue
        valid[key] = None

    # Step 2: drop inflection variants (or same-lemma pairs) of other kept pairs.
    kept_ids = set(valid.keys())

    def lemmas(w: str) -> set[str]:
        return forms.get(w) or {w}

    kept: list[tuple[str, str]] = []
    for a, b in valid:
        reason = None
        for x in lemmas(a):
            for y in lemmas(b):
                if (x, y) == (a, b) or (y, x) == (a, b):
                    continue
                if x == y:
                    reason = "dropped: same lemma (two forms of one word)"
                    break
                if tuple(sorted((x, y))) in kept_ids:
                    reason = "dropped: inflected variant of another kept pair"
                    break
            if reason:
                break
        if reason:
            stats[reason] += 1
        else:
            kept.append((a, b))

    # Step 3: build groups.
    groups = [build_group(a, b, ecdict, extras, defs, tatoeba, index) for a, b in kept]
    groups.sort(key=lambda g: sort_key(g, ecdict, extras))

    stats["pairs kept"] = len(groups)
    stats["groups with >=1 quiz"] = sum(1 for g in groups if g["quizzes"])
    stats["total quizzes"] = sum(len(g["quizzes"]) for g in groups)

    # Self-checks on quizzes.
    for g in groups:
        w1, w2 = g["id"].split("-", 1)
        for q in g["quizzes"]:
            assert q["sentence"].count("___") == 1, g["id"]
            assert q["answer"] in (w1, w2), g["id"]
            other = w2 if q["answer"] == w1 else w1
            assert not has_token(q["sentence"], other), g["id"]
            assert not has_token(q["sentence"], q["answer"]), g["id"]

    OUT_FILE.parent.mkdir(parents=True, exist_ok=True)
    payload = {"source": "languagetool", "groups": groups}
    with OUT_FILE.open("w", encoding="utf-8", newline="\n") as f:
        json.dump(payload, f, ensure_ascii=False, indent=1)
        f.write("\n")

    print("== stats ==")
    for k in sorted(stats):
        print(f"{k}: {stats[k]}")
    print(f"file size: {OUT_FILE.stat().st_size} bytes")
    print(f"output: {OUT_FILE}")
    print("first 15 group ids:")
    for g in groups[:15]:
        print(f"  {g['id']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
