#!/usr/bin/env python3
"""Build assets/phrases/ JSON for the 短语 practice page.

Outputs (UTF-8, LF, ensure_ascii=False, indent=1):
- assets/phrases/phrasal_verbs.json   (source: phrasal_verbs)
- assets/phrases/oxford_phrases.json  (source: oxford_phrases)

Inputs (all under the repo root):
- wordlists/02_phrasal_verbs/common-phrasals-verbs.csv  TSV: phrasal, meaning, significado, phrase, frase, position
- wordlists/02_phrasal_verbs/778-common-phrasal.csv     TSV, same columns (extra example sentences only)
- wordlists/02_phrasal_verbs/phrasal.verbs.build.json   derivatives, descriptions, examples, synonyms
- assets/dict/phrasal_forms.tsv                         form<TAB>lemma
- wordlists/03_oxford_phrases_and_collocations/oxford-phrase.csv  word, level, pos, urls
- assets/dict/ecdict_lite.tsv                           ECDICT: key=[0], translation=[3], rank=[8]
- assets/dict/dict_extras.tsv                           CEFR=[2]
- wordlists/06_bilingual_examples/cmn.txt               Tatoeba en<TAB>zh<TAB>attribution
"""

from __future__ import annotations

import csv
import json
import random
import re
import sys
import zlib
from collections import Counter, defaultdict
from pathlib import Path
from typing import NamedTuple

ROOT = Path(__file__).resolve().parent.parent
WORDLISTS = ROOT / "wordlists"
DICT_DIR = ROOT / "assets" / "dict"
OUT_DIR = ROOT / "assets" / "phrases"

PHRASAL_CSV = WORDLISTS / "02_phrasal_verbs" / "common-phrasals-verbs.csv"
PHRASAL_SUBSET_CSV = WORDLISTS / "02_phrasal_verbs" / "778-common-phrasal.csv"
PHRASAL_JSON = WORDLISTS / "02_phrasal_verbs" / "phrasal.verbs.build.json"
PHRASAL_FORMS = DICT_DIR / "phrasal_forms.tsv"
OXFORD_CSV = WORDLISTS / "03_oxford_phrases_and_collocations" / "oxford-phrase.csv"
OXFORD_DEFS_CSV = (
    WORDLISTS / "03_oxford_phrases_and_collocations"
    / "oxford3000_vocabulary_with_collocations_and_definitions_datasets.csv"
)
ECDICT_LITE = DICT_DIR / "ecdict_lite.tsv"
DICT_EXTRAS = DICT_DIR / "dict_extras.tsv"
TATOEBA = WORDLISTS / "06_bilingual_examples" / "cmn.txt"
OUT_PHRASAL = OUT_DIR / "phrasal_verbs.json"
OUT_OXFORD = OUT_DIR / "oxford_phrases.json"

CEFR_ORDER = {"A1": 1, "A2": 2, "B1": 3, "B2": 4, "C1": 5, "C2": 6}
COMMON_PARTICLES = [
    "up", "down", "in", "out", "on", "off", "over", "away", "back", "through",
    "about", "along", "for", "with", "into",
]
PLACEHOLDERS = {"sb", "sth"}
# Words that do not make a good headword for grouping oxford phrases.
HEADWORD_SKIP = {
    "a", "an", "the", "to", "of", "in", "on", "at", "for", "with", "by", "from",
    "as", "into", "it", "one's", "sb", "sth",
}
MEANING_MAX = 40
MAX_SENSES = 3
MAX_RELATED = 5
MAX_SYNONYMS = 5
EXAMPLE_MIN, EXAMPLE_MAX = 5, 16
QUIZ_MIN, QUIZ_MAX = 4, 18
EXTRA_MIN, EXTRA_MAX = 3, 30
PARTICLE_QUIZZES_MAX = 2
PHRASE_QUIZZES_MAX_OXFORD = 2
PHRASE_QUIZZES_MAX_PHRASAL = 1  # fallback when a phrasal verb has no particle quiz
UNRANKED = 10**6

TOKEN_RE = re.compile(r"[A-Za-z]+(?:['’][A-Za-z]+)*")
COUNT_RE = re.compile(r"[A-Za-z0-9]+(?:['’][A-Za-z]+)*")
POS_RE = re.compile(r"^[a-z]+\.\s*")
DOMAIN_TAG_RE = re.compile(r"\[[^\]]*\]")
PAREN_RE = re.compile(r"\s*\([^)]*\)")
ELLIPSIS_RE = re.compile(r"\s*(?:…|\.{3})[?!]?$")
ZH_SPLIT_RE = re.compile(r"[；;，,、]")

# Common traditional-only characters (same list as build_confusables.py).
# A Tatoeba translation containing any of them is skipped.
TRADITIONAL_CHARS = set(
    "們個這來會說時對過還麼為從後發國學點樣現聽開關見問題長書車東買賣電話門錢讓認識覺讀"
    "寫幾愛氣頭臉體實應該經變邊遠親歡記謝請隻誰無與萬沒當給難習慣歲機場離開運動場鐘錶"
    "這裡哪裏輕重鬆緊華語語言總統彈們嗎幫們準備隊員區塊團結險級條歷蘭農廠廣義烏龜鳥魚"
    "飛馬雞鴨貓狗們網絡腦藥醫院護觀衆眾劇樂團戲紅綠藍黃黑顏色線紙筆筆記課試題絕對壞處"
    "願望夢費贏輸換錯誤處理節約興趣熱鬧靜聲響燈陽陰雲雪霧颱風壓寬窄邊緣產業層樓築礎張"
)


class Sent(NamedTuple):
    en: str
    zh: str
    toks: list  # [(normalized_token, start, end)]


class Res(NamedTuple):
    ecdict: dict[str, str]
    ecdict_rank: dict[str, int]
    cefr: dict[str, str]
    json_info: dict[str, dict]
    oxford_defs: dict[str, dict]
    forms: dict[str, list[str]]
    sents: list[Sent]
    index: dict[str, list[int]]


# ---------------------------------------------------------------- text helpers


def clean_text(s: str | None) -> str:
    return " ".join((s or "").split())


def clean_sense(s: str | None) -> str:
    return clean_text(s).rstrip(".;:；。").strip()


def clean_phrase(s: str | None) -> str:
    """Lowercase phrase; drop trailing ellipsis and parenthesised optional words."""
    text = clean_text(s).lower()
    text = ELLIPSIS_RE.sub("", text)
    text = PAREN_RE.sub("", text)
    return clean_text(text)


def phrase_id(phrase: str) -> str:
    return re.sub(r"[^a-z0-9]+", "-", phrase.lower()).strip("-")


def tokenize(text: str) -> list[tuple[str, int, int]]:
    return [
        (m.group(0).lower().replace("’", "'"), m.start(), m.end())
        for m in TOKEN_RE.finditer(text)
    ]


def pattern(text: str) -> tuple[str, ...]:
    return tuple(t for t, _, _ in tokenize(text))


def word_count(text: str) -> int:
    return len(COUNT_RE.findall(text))


def ends_naturally(text: str) -> bool:
    return text.rstrip().endswith((".", "!", "?"))


def strip_zh_end(zh: str) -> str:
    return zh.rstrip("。！？!?.；;，, ")


def first_clause(zh: str) -> str:
    return ZH_SPLIT_RE.split(zh)[0].strip()


def zh_meaning(translation: str) -> str:
    """ECDICT Chinese: first 2 senses, up to 2 items each, [tags] removed, <= 40 chars."""
    if not translation:
        return ""
    senses = [s.strip() for s in translation.split("\\n") if s.strip()]
    # Skip senses marked with a specialist field ([计], [医], ...) unless
    # nothing else is left: they are jargon such as "be: 后端，总线允许".
    general = [s for s in senses if not POS_RE.sub("", s).lstrip().startswith("[")]
    senses = (general or senses)[:2]
    seen: set[str] = set()
    chunks: list[str] = []
    for raw in senses:
        line = DOMAIN_TAG_RE.sub("", POS_RE.sub("", raw))
        taken: list[str] = []
        for part in ZH_SPLIT_RE.split(line):
            part = part.strip(" .。")
            if not part or "..." in part or part in seen:
                continue
            seen.add(part)
            taken.append(part)
            if len(taken) == 2:
                break
        if taken:
            chunks.append("，".join(taken))
    meaning = "；".join(chunks)
    while len(meaning) > MEANING_MAX and chunks:
        chunks.pop()
        meaning = "；".join(chunks)
    return meaning


def occurrences(
    toks: list[tuple[str, int, int]], text: str, pats: list[tuple[str, ...]]
) -> list[tuple[int, int]]:
    """Token spans [i, j) where any pattern matches contiguously (whitespace gaps only)."""
    found: set[tuple[int, int]] = set()
    total = len(toks)
    for pat in pats:
        n = len(pat)
        for i in range(total - n + 1):
            if toks[i][0] != pat[0]:
                continue
            if any(toks[i + k][0] != pat[k] for k in range(1, n)):
                continue
            if any(text[toks[i + k][2]:toks[i + k + 1][1]].strip() for k in range(n - 1)):
                continue
            found.add((i, i + n))
    return sorted(found)


# ---------------------------------------------------------------- loaders


def load_ecdict() -> dict[str, str]:
    out: dict[str, str] = {}
    with ECDICT_LITE.open("r", encoding="utf-8") as f:
        for line in f:
            parts = line.rstrip("\r\n").split("\t")
            if len(parts) < 4:
                continue
            key = parts[0].strip().lower()
            if key and parts[3].strip() and key not in out:
                out[key] = parts[3].strip()
    return out


def load_ecdict_rank() -> dict[str, int]:
    """ECDICT frequency rank (column 8); 0 or missing means unknown."""
    out: dict[str, int] = {}
    with ECDICT_LITE.open("r", encoding="utf-8") as f:
        for line in f:
            parts = line.rstrip("\r\n").split("\t")
            if len(parts) < 9:
                continue
            key = parts[0].strip().lower()
            try:
                rank = int(parts[8])
            except ValueError:
                continue
            if key and rank > 0 and key not in out:
                out[key] = rank
    return out


def load_cefr() -> dict[str, str]:
    out: dict[str, str] = {}
    with DICT_EXTRAS.open("r", encoding="utf-8") as f:
        for line in f:
            parts = line.rstrip("\r\n").split("\t")
            if len(parts) < 3:
                continue
            key = parts[0].strip().lower()
            cefr = parts[2].strip().upper()
            if key and cefr in CEFR_ORDER and key not in out:
                out[key] = cefr
    return out


def load_oxford_defs() -> dict[str, dict]:
    """Oxford 3000 definitions file: fallback English definition/example/synonyms."""
    out: dict[str, dict] = {}
    for r in read_csv_rows(OXFORD_DEFS_CSV, ",", "utf-8-sig"):
        key = clean_phrase(r.get("Word"))
        if key and key not in out:
            out[key] = {
                "definition": clean_sense(r.get("Definition")),
                "example": clean_text(r.get("Example Sentence")),
                "synonyms": [s for s in (clean_text(x) for x in (r.get("Synonyms") or "").split(",")) if s],
                "forms": [f for f in (clean_text(x) for x in (r.get("Related Forms") or "").split(",")) if f and f.lower() != "none"],
            }
    return out


def load_json() -> dict[str, dict]:
    with PHRASAL_JSON.open("r", encoding="utf-8") as f:
        data = json.load(f)
    out: dict[str, dict] = {}
    for raw_key, info in data.items():
        key = clean_text(raw_key).lower()
        if key and isinstance(info, dict):
            out.setdefault(key, info)
    return out


def load_forms() -> dict[str, list[str]]:
    out: dict[str, list[str]] = defaultdict(list)
    with PHRASAL_FORMS.open("r", encoding="utf-8") as f:
        for line in f:
            parts = line.rstrip("\r\n").split("\t")
            if len(parts) >= 2:
                form, lemma = clean_text(parts[0]).lower(), clean_text(parts[1]).lower()
                if form and lemma and form != lemma and form not in out[lemma]:
                    out[lemma].append(form)
    return out


def load_tatoeba() -> list[Sent]:
    sents: list[Sent] = []
    with TATOEBA.open("r", encoding="utf-8") as f:
        for raw in f:
            parts = raw.rstrip("\r\n").split("\t")
            if len(parts) < 2:
                continue
            en, zh = parts[0].strip(), parts[1].strip()
            # Tatoeba mixes traditional and simplified Chinese; keep simplified only.
            if en and zh and not (set(zh) & TRADITIONAL_CHARS):
                sents.append(Sent(en, zh, tokenize(en)))
    return sents


def build_index(sents: list[Sent]) -> dict[str, list[int]]:
    index: dict[str, list[int]] = defaultdict(list)
    for sid, sent in enumerate(sents):
        for tok in {t for t, _, _ in sent.toks}:
            index[tok].append(sid)
    return index


def read_csv_rows(path: Path, delimiter: str, encoding: str) -> list[dict]:
    with path.open("r", encoding=encoding, newline="") as f:
        return list(csv.DictReader(f, delimiter=delimiter, quoting=csv.QUOTE_NONE))


# ---------------------------------------------------------------- record building


def base_forms(key: str, info: dict, res: Res) -> list[str]:
    """Inflected forms of the phrase (same token count, same particle tail)."""
    key_pat = pattern(key)
    out: list[str] = []
    raw_forms = list(info.get("derivatives") or []) + res.forms.get(key, [])
    for raw in raw_forms:
        form = clean_text(str(raw)).lower()
        if not form or form == key or form in out:
            continue
        form_pat = pattern(form)
        if len(form_pat) != len(key_pat) or not form_pat:
            continue
        out.append(form)
    return out


def synonyms_of(key: str, info: dict) -> list[str]:
    out: list[str] = []
    for raw in info.get("synonyms") or []:
        syn = clean_text(str(raw)).lower()
        if syn and syn != key and syn not in out:
            out.append(syn)
    return out[:MAX_SYNONYMS]


def ecdict_lookup(res: Res, phrase: str) -> str:
    """Try the phrase, then the phrase without placeholders (e.g. 'add to sth' -> 'add to')."""
    for key in (phrase, clean_text(" ".join(t for t in phrase.split() if t not in PLACEHOLDERS))):
        if key and key in res.ecdict:
            return zh_meaning(res.ecdict[key])
    return ""


def make_rec(
    phrase: str, kind: str, level: str, rank: int, res: Res, info: dict,
    senses: list[str], extra_examples: list[str], tags: list[str],
) -> dict:
    pat = pattern(phrase)
    particle = pat[1:] if kind == "phrasal" else ()
    head = pat[0] if kind == "phrasal" else next(
        (t for t in pat if t not in HEADWORD_SKIP and t not in PLACEHOLDERS), pat[0]
    )
    forms = base_forms(phrase, info, res)
    return {
        "id": phrase_id(phrase),
        "phrase": phrase,
        "kind": kind,
        "level": level,
        "rank": rank,
        "zh": ecdict_lookup(res, phrase),
        "meaningEn": senses[0] if senses else "",
        "senses": senses[:MAX_SENSES],
        "forms": forms,
        "synonyms": synonyms_of(phrase, info),
        "pat": pat,
        "pats": [pat] + [p for p in (pattern(f) for f in forms) if p != pat],
        "particle": particle,
        "placeholder": any(t in PLACEHOLDERS for t in pat),
        "group": head,
        "extra_examples": extra_examples,
        "examples": [],
        "tags": tags,
    }


def richness(rec: dict) -> int:
    return (
        bool(rec["zh"]) + bool(rec["meaningEn"]) + len(rec["senses"])
        + len(rec["forms"]) + len(rec["synonyms"]) + len(rec["examples"])
    )


def dedupe(recs: list[dict], stats: Counter) -> list[dict]:
    by_id: dict[str, dict] = {}
    for rec in recs:
        cur = by_id.get(rec["id"])
        if cur is None:
            by_id[rec["id"]] = rec
            continue
        stats["duplicate ids (kept richer)"] += 1
        if richness(rec) > richness(cur):
            by_id[rec["id"]] = rec
    return list(by_id.values())


def build_phrasal(res: Res, stats: Counter) -> list[dict]:
    rows: dict[str, dict] = {}
    for r in read_csv_rows(PHRASAL_CSV, "\t", "utf-8-sig"):
        key = clean_text(r.get("phrasal")).lower()
        if not key:
            continue
        d = rows.setdefault(key, {"position": None, "senses": [], "examples": []})
        try:
            pos = int(clean_text(r.get("position")))
        except ValueError:
            pos = None
        if pos is not None and (d["position"] is None or pos < d["position"]):
            d["position"] = pos
        sense = clean_sense(r.get("meaning"))
        if sense and sense not in d["senses"]:
            d["senses"].append(sense)
        ex = clean_text(r.get("phrase"))
        if ex and ex not in d["examples"]:
            d["examples"].append(ex)
    subset_keys: set[str] = set()
    for r in read_csv_rows(PHRASAL_SUBSET_CSV, "\t", "utf-8-sig"):
        key = clean_text(r.get("phrasal")).lower()
        subset_keys.add(key)
        ex = clean_text(r.get("phrase"))
        if key in rows and ex and ex not in rows[key]["examples"]:
            rows[key]["examples"].append(ex)
    stats["phrasal verbs in csv"] = len(rows)

    recs: list[dict] = []
    for key, d in rows.items():
        info = res.json_info.get(key, {})
        json_examples = [clean_text(str(e)) for e in (info.get("examples") or [])]
        senses = d["senses"] or [clean_sense(str(x)) for x in (info.get("descriptions") or [])]
        rec = make_rec(
            key, "phrasal", res.cefr.get(key, ""),
            d["position"] if d["position"] is not None else UNRANKED,
            res, info, senses, d["examples"] + json_examples, ["短语动词"],
        )
        rec["in778"] = key in subset_keys
        recs.append(rec)
    recs.sort(key=lambda r: (r["rank"], r["phrase"]))
    return recs


def build_oxford(res: Res, stats: Counter) -> list[dict]:
    rows: list[tuple[str, str, int]] = []
    for idx, r in enumerate(read_csv_rows(OXFORD_CSV, ",", "utf-8-sig")):
        level = clean_text(r.get("level")).upper()
        phrase = clean_phrase(r.get("word"))
        if level in CEFR_ORDER and phrase:
            rows.append((phrase, level, idx))
    rows.sort(key=lambda x: (CEFR_ORDER[x[1]], x[2]))
    level_counts: Counter = Counter()
    recs: list[dict] = []
    for phrase, level, _ in rows:
        level_counts[level] += 1
        info = dict(res.json_info.get(phrase, {}))
        defs = res.oxford_defs.get(phrase)
        if defs:
            # Fill gaps from the Oxford 3000 definitions file.
            if not info.get("descriptions") and defs["definition"]:
                info["descriptions"] = [defs["definition"]]
            if not info.get("synonyms") and defs["synonyms"]:
                info["synonyms"] = defs["synonyms"]
            if not info.get("derivatives") and defs["forms"]:
                info["derivatives"] = defs["forms"]
        senses = [clean_sense(str(x)) for x in (info.get("descriptions") or [])]
        json_examples = [clean_text(str(e)) for e in (info.get("examples") or [])]
        if defs and defs["example"]:
            json_examples.append(defs["example"])
        recs.append(make_rec(
            phrase, "phrase", level, level_counts[level], res, info,
            [s for s in senses if s], json_examples, ["牛津短语", level],
        ))
    return recs


# ---------------------------------------------------------------- examples and quizzes


def tatoeba_hits(rec: dict, res: Res) -> list[tuple[Sent, list[tuple[int, int]]]]:
    ids: set[int] = set()
    for pat in rec["pats"]:
        rare = min(pat, key=lambda t: len(res.index.get(t, ())))
        ids.update(res.index.get(rare, ()))
    hits = []
    for sid in sorted(ids):
        sent = res.sents[sid]
        occ = occurrences(sent.toks, sent.en, rec["pats"])
        if occ:
            hits.append((sent, occ))
    return hits


def pick_examples(rec: dict, hits: list) -> list[dict]:
    natural = [
        (sent, occ) for sent, occ in hits
        if EXAMPLE_MIN <= word_count(sent.en) <= EXAMPLE_MAX
        and ends_naturally(sent.en) and sent.en[:1].isupper()
    ]
    natural.sort(key=lambda h: (word_count(h[0].en), len(h[0].en), h[0].en))
    out: list[dict] = []
    seen: set[str] = set()
    for sent, _ in natural + sorted(hits, key=lambda h: (len(h[0].en), h[0].en)):
        if len(out) == 2:
            break
        if sent.en not in seen:
            seen.add(sent.en)
            out.append({"en": sent.en, "zh": sent.zh})
    for en in rec["extra_examples"]:
        if len(out) == 2:
            break
        if en not in seen:
            seen.add(en)
            out.append({"en": en, "zh": ""})
    return out


def quiz_candidates(rec: dict, hits: list) -> list[tuple[str, str, list, tuple[int, int]]]:
    """(en, zh, toks, span) for sentences with exactly one phrase occurrence."""
    cands = []
    for sent, occ in hits:
        n = word_count(sent.en)
        if QUIZ_MIN <= n <= QUIZ_MAX and ends_naturally(sent.en) and len(occ) == 1:
            cands.append((sent.en, sent.zh, sent.toks, occ[0]))
    for en in rec["extra_examples"]:
        toks = tokenize(en)
        n = word_count(en)
        if EXTRA_MIN <= n <= EXTRA_MAX and ends_naturally(en):
            occ = occurrences(toks, en, rec["pats"])
            if len(occ) == 1:
                cands.append((en, "", toks, occ[0]))
    cands.sort(key=lambda c: (0 if c[1] else 1, abs(word_count(c[0]) - 9), c[0]))
    return cands


def make_quiz(
    rec: dict, qtype: str, en: str, zh: str, blank_start: int, blank_end: int,
    answer: str, options: list[str], idx: int,
) -> dict:
    rng = random.Random(zlib.crc32(f"{rec['id']}|{idx}|{en}".encode("utf-8")))
    opts = list(options)
    rng.shuffle(opts)
    return {
        "type": qtype,
        "sentence": en[:blank_start] + "___" + en[blank_end:],
        "answer": answer,
        "options": opts,
        "explanationZh": explanation(rec, zh),
    }


def explanation(rec: dict, sentence_zh: str) -> str:
    if rec["zh"]:
        head = f"{rec['phrase']} 意为「{first_clause(rec['zh'])}」"
    elif rec["meaningEn"]:
        head = f"{rec['phrase']}：{rec['meaningEn']}"
    else:
        head = rec["phrase"]
    text = head + "。"
    if sentence_zh:
        text += f"句意：{strip_zh_end(sentence_zh)}。"
    return text


def particle_quizzes(rec: dict, cands: list, group_recs: list[dict]) -> list[dict]:
    particle = rec["particle"]
    k = len(particle)
    if not k or rec["placeholder"]:
        return []
    answer_pool = [" ".join(o["particle"]) for o in group_recs if o is not rec and o["particle"]]
    out: list[dict] = []
    used: set[str] = set()
    for en, zh, toks, (i, j) in cands:
        if j - i <= k or tuple(t for t, _, _ in toks[j - k:j]) != particle:
            continue
        if en in used:
            continue
        s, e = toks[j - k][1], toks[j - 1][2]
        answer = clean_text(en[s:e]).lower()
        distractors: list[str] = []
        for cand in answer_pool + COMMON_PARTICLES:
            if cand != answer and cand not in distractors:
                distractors.append(cand)
            if len(distractors) == 3:
                break
        if len(distractors) < 3:
            continue
        used.add(en)
        out.append(make_quiz(
            rec, "particle", en, zh, s, e, answer, [answer] + distractors, len(out),
        ))
        if len(out) == PARTICLE_QUIZZES_MAX:
            break
    return out


def phrase_quizzes(
    rec: dict, cands: list, group_recs: list[dict], oxford_pool: list[dict], limit: int,
) -> list[dict]:
    particle = rec["particle"]
    k = len(particle)
    out: list[dict] = []
    used: set[str] = set()
    for en, zh, toks, (i, j) in cands:
        if en in used or rec["placeholder"]:
            continue
        s, e = toks[i][1], toks[j - 1][2]
        answer = clean_text(en[s:e]).lower()
        distractors: list[str] = []
        if rec["kind"] == "phrasal":
            # Same verb form as the sentence, other particles of the same verb.
            if j - i - k < 1:
                continue
            verb = clean_text(en[toks[i][1]:toks[j - k - 1][2]]).lower()
            for o in group_recs:
                if o is rec or not o["particle"]:
                    continue
                cand = f"{verb} {' '.join(o['particle'])}"
                if cand != answer and cand not in distractors:
                    distractors.append(cand)
        else:
            rng = random.Random(zlib.crc32(f"{rec['id']}|{en}".encode("utf-8")))
            ranked = []
            for o in oxford_pool:
                if o is rec or o["id"] == rec["id"]:
                    continue
                shared = len((set(o["pat"]) & set(rec["pat"])) - HEADWORD_SKIP)
                gap = abs(CEFR_ORDER[o["level"]] - CEFR_ORDER[rec["level"]])
                ranked.append((-shared, gap, abs(len(o["pat"]) - len(rec["pat"])), rng.random(), o))
            ranked.sort(key=lambda x: x[:4])
            for *_, o in ranked:
                cand = " ".join(o["pat"])
                if cand == answer or cand in distractors:
                    continue
                if occurrences(toks, en, [o["pat"]]):
                    continue
                distractors.append(cand)
                if len(distractors) == 3:
                    break
        distractors = distractors[:3]
        if len(distractors) < 3 or any(
            occurrences(toks, en, [pattern(d)]) for d in distractors
        ):
            continue
        used.add(en)
        out.append(make_quiz(
            rec, "phrase", en, zh, s, e, answer, [answer] + distractors, len(out),
        ))
        if len(out) == limit:
            break
    return out


def finalize(recs: list[dict], res: Res, oxford_pool: list[dict] | None, stats: Counter) -> None:
    """Attach examples and quizzes to each record."""
    groups: dict[str, list[dict]] = defaultdict(list)
    for rec in recs:
        groups[rec["group"]].append(rec)
    for rec in recs:
        hits = tatoeba_hits(rec, res)
        rec["tatoeba_count"] = len(hits)
        rec["examples"] = pick_examples(rec, hits)
        cands = quiz_candidates(rec, hits)
        group_recs = groups[rec["group"]]
        if rec["kind"] == "phrasal":
            quizzes = particle_quizzes(rec, cands, group_recs)
            if not quizzes:
                quizzes = phrase_quizzes(
                    rec, cands, group_recs, [], PHRASE_QUIZZES_MAX_PHRASAL
                )
        else:
            quizzes = phrase_quizzes(
                rec, cands, group_recs, oxford_pool or [], PHRASE_QUIZZES_MAX_OXFORD
            )
        rec["quizzes"] = quizzes


def sort_phrasal_by_usefulness(recs: list[dict], res: Res) -> None:
    """Tier 0-3 (778 subset + meaning + quiz, meaning + quiz, quiz, rest), then
    Tatoeba hit count descending, then ECDICT rank of the verb ascending.
    Sets rec["rank"] to the new 1-based position."""

    def tier(rec: dict) -> int:
        has_zh = bool(rec["zh"])
        has_quiz = bool(rec["quizzes"])
        if rec["in778"] and has_zh and has_quiz:
            return 0
        if has_zh and has_quiz:
            return 1
        if has_quiz:
            return 2
        return 3

    def key(rec: dict) -> tuple:
        verb_rank = res.ecdict_rank.get(rec["group"], 0) or UNRANKED
        return (tier(rec), -rec["tatoeba_count"], verb_rank, rec["phrase"])

    recs.sort(key=key)
    for pos, rec in enumerate(recs, 1):
        rec["rank"] = pos


def related_of(rec: dict, group_recs: list[dict]) -> list[str]:
    return [o["phrase"] for o in group_recs if o is not rec][:MAX_RELATED]


def attach_related_and_convert(recs: list[dict]) -> list[dict]:
    groups: dict[str, list[dict]] = defaultdict(list)
    for rec in recs:
        groups[rec["group"]].append(rec)
    items = []
    for rec in recs:
        rec["related"] = related_of(rec, groups[rec["group"]])
        items.append(to_item(rec))
    return items


def to_item(rec: dict) -> dict:
    return {
        "id": rec["id"],
        "phrase": rec["phrase"],
        "kind": rec["kind"],
        "level": rec["level"],
        "rank": rec["rank"],
        "meaningZh": rec["zh"],
        "meaningEn": rec["meaningEn"],
        "senses": [{"en": s, "zh": ""} for s in rec["senses"]],
        "examples": rec["examples"],
        "forms": rec["forms"],
        "synonyms": rec["synonyms"],
        "related": rec["related"],
        "quizzes": rec["quizzes"],
        "tags": rec["tags"],
    }


def write_json(path: Path, source: str, items: list[dict]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    payload = {"source": source, "items": items}
    with path.open("w", encoding="utf-8", newline="\n") as f:
        json.dump(payload, f, ensure_ascii=False, indent=1)
        f.write("\n")


def report(label: str, path: Path, items: list[dict], stats: Counter) -> None:
    quizzes = [q for it in items for q in it["quizzes"]]
    by_type = Counter(q["type"] for q in quizzes)
    print(f"== {label} ({path.name}) ==")
    print(f"items: {len(items)}")
    print(f"with meaningZh: {sum(1 for it in items if it['meaningZh'])}")
    print(f"with examples: {sum(1 for it in items if it['examples'])}")
    print(f"with >=1 quiz: {sum(1 for it in items if it['quizzes'])}")
    print(f"quizzes total: {len(quizzes)}  by type: {dict(by_type)}")
    print(f"file size: {path.stat().st_size} bytes")
    print("first 15 ids: " + ", ".join(it["id"] for it in items[:15]))
    for k in sorted(stats):
        print(f"  {k}: {stats[k]}")
    print()


def main() -> int:
    stats: Counter = Counter()
    sents = load_tatoeba()
    stats["tatoeba simplified pairs"] = len(sents)
    res = Res(
        ecdict=load_ecdict(),
        ecdict_rank=load_ecdict_rank(),
        cefr=load_cefr(),
        json_info=load_json(),
        oxford_defs=load_oxford_defs(),
        forms=load_forms(),
        sents=sents,
        index=build_index(sents),
    )

    phrasal_stats: Counter = Counter()
    phrasal = build_phrasal(res, phrasal_stats)
    phrasal = dedupe(phrasal, phrasal_stats)
    before = len(phrasal)
    phrasal = [r for r in phrasal if r["zh"] or r["meaningEn"]]
    phrasal_stats["dropped: no Chinese or English meaning"] = before - len(phrasal)
    finalize(phrasal, res, None, phrasal_stats)
    sort_phrasal_by_usefulness(phrasal, res)
    phrasal_items = attach_related_and_convert(phrasal)
    write_json(OUT_PHRASAL, "phrasal_verbs", phrasal_items)

    oxford_stats: Counter = Counter()
    oxford = build_oxford(res, oxford_stats)
    oxford_stats["oxford rows"] = len(oxford)
    oxford = dedupe(oxford, oxford_stats)
    before = len(oxford)
    oxford = [r for r in oxford if r["zh"] or r["meaningEn"]]
    oxford_stats["dropped: no Chinese or English meaning"] = before - len(oxford)
    pool = [r for r in oxford if not r["placeholder"]]
    finalize(oxford, res, pool, oxford_stats)
    oxford_items = attach_related_and_convert(oxford)
    write_json(OUT_OXFORD, "oxford_phrases", oxford_items)

    print("== stats ==")
    for k in sorted(stats):
        print(f"{k}: {stats[k]}")
    print()
    report("phrasal verbs", OUT_PHRASAL, phrasal_items, phrasal_stats)
    report("oxford phrases", OUT_OXFORD, oxford_items, oxford_stats)
    return 0


if __name__ == "__main__":
    sys.exit(main())
