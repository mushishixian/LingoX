#!/usr/bin/env python3
"""Build offline dictionary extras (dict_extras.tsv and phrasal_forms.tsv)
from the downloaded wordlists/ and existing ECDICT assets.

Output files (UTF-8, LF, sorted by key.encode('utf-8') for binary search):
1. assets/dict/dict_extras.tsv (11 tab-separated columns):
   key, countability, cefr, variant, confusables, collocations,
   synonyms, antonyms, family, example, phrasal
2. assets/dict/phrasal_forms.tsv (2 tab-separated columns):
   form, lemma

Column 9 (example) holds up to 2 Tatoeba en-zh bilingual examples for the
key, joined by "|||", each as "en||zh". Matching uses English sentence tokens
plus ECDICT inflection forms (lemma) via ecdict_forms.tsv.
"""

from __future__ import annotations

import csv
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
WORDLISTS = ROOT / "wordlists"
DICT_DIR = ROOT / "assets" / "dict"

ECDICT_LITE = DICT_DIR / "ecdict_lite.tsv"
ECDICT_FORMS = DICT_DIR / "ecdict_forms.tsv"
OUT_EXTRAS = DICT_DIR / "dict_extras.tsv"
OUT_PHRASAL_FORMS = DICT_DIR / "phrasal_forms.tsv"

CEFR_ORDER = {"A1": 1, "A2": 2, "B1": 3, "B2": 4, "C1": 5, "C2": 6}
WORD_TOKEN_RE = re.compile(r"[a-z]+(?:'[a-z]+)?")


def clean_field(text: str) -> str:
    return (
        text.replace("\t", " ")
        .replace("\r", " ")
        .replace("\n", " ")
        .replace("|", ",")
        .strip()
    )


def clean_colon(text: str) -> str:
    return clean_field(text).replace(":", " -")


def load_ecdict() -> tuple[set[str], set[str], set[str]]:
    """Returns (all_keys, top_8k_keys, top_20k_keys)."""
    all_keys: set[str] = set()
    top_8k: set[str] = set()
    top_20k: set[str] = set()
    with ECDICT_LITE.open("r", encoding="utf-8") as f:
        for line in f:
            parts = line.rstrip("\r\n").split("\t")
            if len(parts) < 9:
                continue
            key = parts[0].strip().lower()
            if not key:
                continue
            all_keys.add(key)
            try:
                rank = int(parts[8])
            except ValueError:
                rank = 0
            if 0 < rank <= 8000:
                top_8k.add(key)
            if 0 < rank <= 20000:
                top_20k.add(key)
    return all_keys, top_8k, top_20k


def load_inflection_pairs() -> set[tuple[str, str]]:
    """Returns {(form, lemma)} from ecdict_forms.tsv."""
    pairs: set[tuple[str, str]] = set()
    with ECDICT_FORMS.open("r", encoding="utf-8") as f:
        for line in f:
            parts = line.rstrip("\r\n").split("\t")
            if len(parts) >= 2:
                pairs.add((parts[0].strip().lower(), parts[1].strip().lower()))
    return pairs


def load_word_list(path: Path) -> set[str]:
    words: set[str] = set()
    with path.open("r", encoding="utf-8") as f:
        for raw in f:
            line = raw.strip()
            if not line or line.startswith("#"):
                continue
            words.add(line.lower())
    return words


def load_cefr(oxford5k_words: set[str]) -> dict[str, str]:
    cefr: dict[str, str] = {}
    for rel in (
        "03_oxford_phrases_and_collocations/oxford-5k.csv",
        "03_oxford_phrases_and_collocations/oxford-phrase.csv",
    ):
        path = WORDLISTS / rel
        is_5k = rel.endswith("oxford-5k.csv")
        with path.open("r", encoding="utf-8-sig", newline="") as f:
            for row in csv.DictReader(f):
                w = (row.get("word") or "").strip().lower()
                lvl = (row.get("level") or "").strip().upper()
                if not w or lvl not in CEFR_ORDER:
                    continue
                if is_5k:
                    oxford5k_words.add(w)
                prev = cefr.get(w)
                if prev is None or CEFR_ORDER[lvl] < CEFR_ORDER[prev]:
                    cefr[w] = lvl
    return cefr


def load_variants() -> dict[str, str]:
    variants: dict[str, str] = {}
    path = WORDLISTS / "04_grammar_and_spelling_pitfalls/en-US-GB.txt"
    with path.open("r", encoding="utf-8") as f:
        for raw in f:
            line = raw.split("#", 1)[0].strip()
            if not line or ";" not in line:
                continue
            us, gb = [p.strip().lower() for p in line.split(";", 1)]
            if not us or not gb or us == gb:
                continue
            variants.setdefault(gb, f"US:{clean_field(us)}")
            variants.setdefault(us, f"UK:{clean_field(gb)}")
    return variants


def load_word_definitions() -> dict[str, str]:
    defs: dict[str, str] = {}
    path = WORDLISTS / "01_confusing_words/word_definitions.txt"
    with path.open("r", encoding="utf-8") as f:
        for raw in f:
            line = raw.strip()
            if not line or line.startswith("#") or "\t" not in line:
                continue
            w, d = line.split("\t", 1)
            w = w.strip().lower()
            d = clean_colon(d)
            if w and d:
                defs[w] = d
    return defs


def _parse_confusion_file(
    path: Path, filter_set: set[str] | None = None
) -> dict[str, list[str]]:
    mapping: dict[str, list[str]] = {}
    with path.open("r", encoding="utf-8") as f:
        for raw in f:
            line = raw.split("#", 1)[0].strip()
            if not line:
                continue
            if "->" in line:
                left, rest = line.split("->", 1)
                right = rest.split(";", 1)[0]
                w1, w2 = left.strip().lower(), right.strip().lower()
                pairs = [(w1, w2)]
            else:
                parts = [p.strip().lower() for p in line.split(";") if p.strip()]
                if len(parts) < 2:
                    continue
                w1, w2 = parts[0], parts[1]
                pairs = [(w1, w2), (w2, w1)]
            for a, b in pairs:
                if not a or not b or a == b:
                    continue
                if filter_set is not None and (a not in filter_set or b not in filter_set):
                    continue
                lst = mapping.setdefault(a, [])
                if b not in lst:
                    lst.append(b)
    return mapping


def _load_homophone_pairs(
    dict_keys: set[str],
) -> dict[str, list[str]]:
    """Homophone pairs/groups (Wiktionary-derived sts10 list + the curated
    pimentel list), kept only when both words are dictionary headwords."""
    mapping: dict[str, list[str]] = {}

    def add(a: str, b: str) -> None:
        if not a or not b or a == b:
            return
        if a not in dict_keys or b not in dict_keys:
            return
        lst = mapping.setdefault(a, [])
        if b not in lst:
            lst.append(b)

    def clean(w: str) -> str:
        w = w.strip().lower()
        return w if w.replace("'", "").isalpha() else ""

    pairs_path = WORDLISTS / "01_confusing_words/homophones_sts10_pairs.txt"
    if pairs_path.exists():
        with pairs_path.open("r", encoding="utf-8") as f:
            for raw in f:
                parts = [clean(p) for p in raw.strip().split(",")]
                if len(parts) >= 2 and parts[0] and parts[1]:
                    add(parts[0], parts[1])
                    add(parts[1], parts[0])

    groups_path = WORDLISTS / "01_confusing_words/homophones_pimentel.csv"
    if groups_path.exists():
        with groups_path.open("r", encoding="utf-8") as f:
            for raw in f:
                words = [clean(p) for p in raw.strip().split(",")]
                words = [w for w in words if w]
                for a in words:
                    for b in words:
                        add(a, b)
    return mapping


def load_confusables(
    ext_filter_words: set[str], dict_keys: set[str]
) -> dict[str, str]:
    defs = load_word_definitions()
    core = _parse_confusion_file(WORDLISTS / "01_confusing_words/confusion_sets.txt")
    homo = _load_homophone_pairs(dict_keys)
    ext = _parse_confusion_file(
        WORDLISTS / "01_confusing_words/confusion_sets_extended.txt",
        filter_set=ext_filter_words,
    )
    out: dict[str, str] = {}
    all_keys = set(core.keys()) | set(homo.keys()) | set(ext.keys())
    for k in all_keys:
        merged: list[str] = []
        for candidate in core.get(k, []) + homo.get(k, []) + ext.get(k, []):
            if candidate not in merged:
                merged.append(candidate)
            if len(merged) >= 3:
                break
        if not merged:
            continue
        items = []
        for c in merged:
            d = defs.get(c, "")
            items.append(f"{clean_colon(c)}:{d}" if d else clean_colon(c))
        out[k] = "|".join(items)
    return out


def _split_csv_list(raw: str, limit: int) -> str:
    items = []
    for part in raw.split(","):
        p = clean_field(part)
        if not p or p.lower() == "none":
            continue
        if p not in items:
            items.append(p)
        if len(items) >= limit:
            break
    return "|".join(items)


def load_oxford3000_extras() -> tuple[dict[str, str], dict[str, str], dict[str, str]]:
    collocations: dict[str, str] = {}
    synonyms: dict[str, str] = {}
    antonyms: dict[str, str] = {}
    path = (
        WORDLISTS
        / "03_oxford_phrases_and_collocations/oxford3000_vocabulary_with_collocations_and_definitions_datasets.csv"
    )
    with path.open("r", encoding="utf-8-sig", newline="") as f:
        for row in csv.DictReader(f):
            w = (row.get("Word") or "").strip().lower()
            if not w:
                continue
            col = _split_csv_list(row.get("Collocations") or "", 4)
            syn = _split_csv_list(row.get("Synonyms") or "", 4)
            ant = _split_csv_list(row.get("Antonyms") or "", 3)
            if col:
                collocations[w] = col
            if syn:
                synonyms[w] = syn
            if ant:
                antonyms[w] = ant
    return collocations, synonyms, antonyms


def load_word_families(
    ecdict_keys: set[str], inflection_pairs: set[tuple[str, str]]
) -> dict[str, str]:
    families: dict[str, str] = {}
    fam_dir = WORDLISTS / "05_word_families"

    groups: list[list[tuple[str, int]]] = []
    for i in range(1, 11):
        path = fam_dir / f"basewrd{i}.txt"
        if not path.exists():
            continue
        current: list[tuple[str, int]] = []
        with path.open("r", encoding="utf-8", errors="replace") as f:
            for raw in f:
                if not raw.strip():
                    continue
                is_member = raw[0] in (" ", "\t")
                parts = raw.strip().split()
                if not parts:
                    continue
                word = parts[0].lower()
                try:
                    freq = int(parts[1]) if len(parts) > 1 else 0
                except ValueError:
                    freq = 0
                if not is_member:
                    if current:
                        groups.append(current)
                    current = [(word, freq)]
                else:
                    current.append((word, freq))
        if current:
            groups.append(current)

    for group in groups:
        # Keep only members present in ECDICT.
        in_dict = [(w, fr) for (w, fr) in group if w in ecdict_keys]
        if len(in_dict) < 2:
            continue
        member_set = {w for (w, _) in in_dict}
        # Drop pure inflections of another member in the same family.
        derivational = [
            (w, fr)
            for (w, fr) in in_dict
            if not any((w, other) in inflection_pairs for other in member_set if other != w)
        ]
        if len(derivational) < 2:
            continue
        derivational.sort(key=lambda x: x[1], reverse=True)
        ordered = [w for (w, _) in derivational]
        for w in ordered:
            siblings = [s for s in ordered if s != w][:6]
            if siblings:
                families[w] = "|".join(clean_field(s) for s in siblings)
    return families


def load_example_forms() -> dict[str, str]:
    """Returns form->lemma mapping from ecdict_forms.tsv (first occurrence wins)."""
    forms: dict[str, str] = {}
    with ECDICT_FORMS.open("r", encoding="utf-8") as f:
        for line in f:
            parts = line.rstrip("\r\n").split("\t")
            if len(parts) < 2:
                continue
            form = parts[0].strip().lower()
            lemma = parts[1].strip().lower()
            if not form or not lemma:
                continue
            forms.setdefault(form, lemma)
    return forms


def load_examples(
    target_keys: set[str], forms: dict[str, str]
) -> dict[str, list[tuple[str, str]]]:
    """Returns key -> list of up to 2 (en, zh) Tatoeba examples, in assignment order.

    Source: wordlists/06_bilingual_examples/tatoeba_cmn_eng.tsv if it exists,
    else fall back to wordlists/06_bilingual_examples/cmn.txt; {} if neither.

    Candidates keep sentences with 20-90 char English and non-empty Chinese;
    score = abs(len(en) - 45), sorted by (score, en, zh) for determinism.

    Token matching via ecdict_forms: each sentence's tokens plus their lemma
    forms must intersect target_keys. Each target key gets at most 2 examples,
    in candidate-score order, skipping a second example whose en equals
    (case-insensitive) the en of an already-assigned example for that key.
    """
    examples: dict[str, list[tuple[str, str]]] = {}
    assigned_ens: dict[str, set[str]] = {}
    path = WORDLISTS / "06_bilingual_examples/tatoeba_cmn_eng.tsv"
    if not path.exists():
        path = WORDLISTS / "06_bilingual_examples/cmn.txt"
    if not path.exists():
        return examples

    candidates: list[tuple[int, str, str]] = []
    with path.open("r", encoding="utf-8") as f:
        for raw in f:
            parts = raw.rstrip("\r\n").split("\t")
            if len(parts) < 2:
                continue
            en = clean_field(parts[0])
            zh = clean_field(parts[1])
            n = len(en)
            if n < 20 or n > 90 or not zh:
                continue
            score = abs(n - 45)
            candidates.append((score, en, zh))
    candidates.sort(key=lambda x: (x[0], x[1], x[2]))

    for _, en, zh in candidates:
        tokens = set(WORD_TOKEN_RE.findall(en.lower()))
        matched = set(tokens) | {forms[t] for t in tokens if t in forms}
        for tok in matched:
            if tok in target_keys and len(examples.get(tok, [])) < 2:
                key = tok
                assigned = assigned_ens.setdefault(key, set())
                if en.lower() in assigned:
                    continue
                assigned.add(en.lower())
                examples.setdefault(key, []).append((en, zh))
    return examples


def load_phrasals(
    ecdict_keys: set[str],
) -> tuple[dict[str, str], list[tuple[str, str]]]:
    phrasals: dict[str, str] = {}
    form_rows: dict[str, str] = {}
    path = WORDLISTS / "02_phrasal_verbs/phrasal.verbs.build.json"
    with path.open("r", encoding="utf-8") as f:
        data = json.load(f)

    for lemma_raw, info in data.items():
        lemma = clean_field(lemma_raw).lower()
        if not lemma or not isinstance(info, dict):
            continue
        descs = info.get("descriptions") or []
        meaning = clean_field(descs[0]) if descs else ""
        ex_list = info.get("examples") or []
        ex = ""
        for cand in ex_list:
            c = clean_field(str(cand))
            if 10 <= len(c) <= 100:
                ex = c
                break
        if meaning:
            phrasals[lemma] = f"{meaning}||{ex}" if ex else meaning

        if lemma in ecdict_keys or lemma in phrasals:
            for deriv_raw in info.get("derivatives") or []:
                deriv = clean_field(str(deriv_raw)).lower()
                if deriv and deriv != lemma and deriv not in form_rows:
                    form_rows[deriv] = lemma

    sorted_forms = sorted(form_rows.items(), key=lambda x: x[0].encode("utf-8"))
    return phrasals, sorted_forms


def main() -> None:
    ecdict_keys, top_8k, top_20k = load_ecdict()
    inflection_pairs = load_inflection_pairs()

    uncountable = load_word_list(
        WORDLISTS / "04_grammar_and_spelling_pitfalls/uncountable.txt"
    )
    partly_countable = load_word_list(
        WORDLISTS / "04_grammar_and_spelling_pitfalls/partlycountable.txt"
    )

    oxford5k_words: set[str] = set()
    cefr = load_cefr(oxford5k_words)
    variants = load_variants()
    confusables = load_confusables(top_20k | oxford5k_words, ecdict_keys)
    collocations, synonyms, antonyms = load_oxford3000_extras()
    families = load_word_families(ecdict_keys, inflection_pairs)
    forms = load_example_forms()
    examples = load_examples(oxford5k_words | set(cefr.keys()) | top_20k, forms)
    phrasals, phrasal_forms = load_phrasals(ecdict_keys)

    all_keys = (
        uncountable
        | partly_countable
        | set(cefr.keys())
        | set(variants.keys())
        | set(confusables.keys())
        | set(collocations.keys())
        | set(synonyms.keys())
        | set(antonyms.keys())
        | set(families.keys())
        | set(examples.keys())
        | set(phrasals.keys())
    )

    rows: list[str] = []
    for key in sorted(all_keys, key=lambda k: k.encode("utf-8")):
        k = clean_field(key).lower()
        if not k:
            continue
        cnt = "U" if k in uncountable else ("CU" if k in partly_countable else "")
        cols = [
            k,
            cnt,
            cefr.get(k, ""),
            variants.get(k, ""),
            confusables.get(k, ""),
            collocations.get(k, ""),
            synonyms.get(k, ""),
            antonyms.get(k, ""),
            families.get(k, ""),
            "|||".join(f"{en}||{zh}" for en, zh in examples.get(k, [])),
            phrasals.get(k, ""),
        ]
        if any(cols[1:]):
            rows.append("\t".join(cols))

    OUT_EXTRAS.write_text("\n".join(rows) + "\n", encoding="utf-8", newline="\n")
    OUT_PHRASAL_FORMS.write_text(
        "\n".join(f"{form}\t{lemma}" for form, lemma in phrasal_forms) + "\n",
        encoding="utf-8",
        newline="\n",
    )
    print(
        f"Wrote {len(rows)} rows to {OUT_EXTRAS} ({OUT_EXTRAS.stat().st_size} bytes)"
    )
    print(
        f"Wrote {len(phrasal_forms)} rows to {OUT_PHRASAL_FORMS} ({OUT_PHRASAL_FORMS.stat().st_size} bytes)"
    )


if __name__ == "__main__":
    main()
