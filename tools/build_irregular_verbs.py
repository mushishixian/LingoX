#!/usr/bin/env python3
"""Build assets/irregular/irregular_verbs.json for the 不规则动词 practice page.

Output (UTF-8, LF, ensure_ascii=False, indent=1):
- assets/irregular/irregular_verbs.json   (source: irregular_verbs)

Inputs (all under the repo root):
- assets/dict/ecdict_forms.tsv   form<TAB>lemma<TAB>type (p past, d past participle, ...)
- assets/dict/ecdict_lite.tsv    ECDICT: key=[0], phonetic=[2], translation=[3], rank=[8]
- assets/dict/dict_extras.tsv    CEFR=[2]
- wordlists/06_bilingual_examples/cmn.txt  Tatoeba en<TAB>zh<TAB>attribution

The ECDICT and Tatoeba loaders, the tokenizer, the sentence index and the
Chinese meaning helper come from build_phrases.py (same folder), so both
tools read the sources the same way. Tatoeba translations with traditional
characters are skipped there (TRADITIONAL_CHARS).
"""

from __future__ import annotations

import difflib
import json
import re
import sys
from collections import Counter, defaultdict
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from build_phrases import (  # noqa: E402
    CEFR_ORDER,
    DICT_EXTRAS,
    ECDICT_LITE,
    build_index,
    ends_naturally,
    load_cefr,
    load_ecdict,
    load_ecdict_rank,
    load_tatoeba,
    tokenize,
    word_count,
    zh_meaning,
)

ROOT = Path(__file__).resolve().parent.parent
DICT_DIR = ROOT / "assets" / "dict"
ECDICT_FORMS = DICT_DIR / "ecdict_forms.tsv"
OUT_FILE = ROOT / "assets" / "irregular" / "irregular_verbs.json"

# Verbs with no CEFR level and a frequency rank above this (or unknown) are
# dropped as rare or archaic.
RARE_RANK = 20000

# Prefixed verbs (over + take = overtake): a prefixed verb whose past and
# past participle are the stem's with the prefix added is a duplicate of the
# stem. It is dropped unless it has a CEFR level or is listed here.
PREFIXES = (
    "over", "under", "with", "out", "up", "mis", "fore", "for", "be", "re",
    "un", "dis", "de", "sub", "pre", "en", "co", "ex",
)
KEEP_PREFIXED = {"undergo", "overcome", "understand", "forgive", "forget", "undo"}

# Archaic or literary verbs (ECDICT lists only old or rare forms for them).
ARCHAIC = {
    "honey", "summons", "inset", "clad", "telecast", "floodlight",
    "hamstring", "skunk", "smite", "slay", "hew", "forgo", "forego",
    "forsake", "wring", "partake", "slink", "interweave", "shear",
}

# Auxiliaries that put the past participle after them ("have gone").
AUX = {
    "have", "has", "had", "having", "been", "be", "being", "was", "were",
    "is", "are", "am", "get", "gets", "got",
}

QUIZ_PER_VERB = 3
QUIZ_PER_KIND = 2
EXAMPLES_PER_VERB = 2
QUIZ_MIN, QUIZ_MAX = 4, 18
EXAMPLE_MIN, EXAMPLE_MAX = 5, 16
VARIANT_RE = re.compile(r"^[a-z]+$")
VOWELS = set("aeiou")


def is_verb(translation: str) -> bool:
    """True when one of the ECDICT senses is a verb (v. / vi. / vt.)."""
    lines = [s.strip() for s in translation.split("\\n")]
    return any(line.startswith(("v.", "vi.", "vt.")) for line in lines)


def load_phonetics() -> dict[str, str]:
    out: dict[str, str] = {}
    with ECDICT_LITE.open("r", encoding="utf-8") as f:
        for line in f:
            parts = line.rstrip("\r\n").split("\t")
            if len(parts) < 3:
                continue
            key = parts[0].strip().lower()
            if key and parts[2].strip() and key not in out:
                out[key] = parts[2].strip()
    return out


def load_forms() -> dict[str, dict[str, set[str]]]:
    """lemma -> {"p": past forms, "d": past participle forms}.

    ecdict_forms.tsv has the inflected forms. It leaves out a form that is
    the lemma itself (came/come, cut/cut), so those come from the exchange
    field of ecdict_lite.tsv (p:came, d:come, ...), which keeps them.
    """
    out: dict[str, dict[str, set[str]]] = defaultdict(
        lambda: {"p": set(), "d": set()}
    )
    with ECDICT_FORMS.open("r", encoding="utf-8") as f:
        for line in f:
            parts = line.rstrip("\r\n").split("\t")
            if len(parts) < 3:
                continue
            form, lemma, kind = (
                parts[0].strip().lower(),
                parts[1].strip().lower(),
                parts[2].strip(),
            )
            if kind not in ("p", "d") or form == lemma:
                continue
            if not (VARIANT_RE.match(form) and VARIANT_RE.match(lemma)):
                continue
            out[lemma][kind].add(form)
    with ECDICT_LITE.open("r", encoding="utf-8") as f:
        for line in f:
            parts = line.rstrip("\r\n").split("\t")
            if len(parts) < 6:
                continue
            lemma = parts[0].strip().lower()
            if not VARIANT_RE.match(lemma):
                continue
            codes = dict(item.split(":", 1) for item in parts[5].split("/")
                         if ":" in item)
            if codes.get("0", lemma) != lemma:
                # An inflection of another word (perceived -> perceive).
                continue
            for kind in ("p", "d"):
                form = codes.get(kind, "").strip().lower()
                if VARIANT_RE.match(form):
                    out[lemma][kind].add(form)
    for lemma, kinds in EXTRA_VARIANTS.items():
        for kind, forms in kinds.items():
            out[lemma][kind].update(forms)
    return out


# Forms ECDICT does not list, that the spec names (got/gotten, learnt,
# dreamt, were). Added to the forms before the regular check.
EXTRA_VARIANTS = {
    "be": {"p": {"were"}},
    "get": {"d": {"gotten"}},
    "learn": {"p": {"learnt"}, "d": {"learnt"}},
    "dream": {"p": {"dreamt"}, "d": {"dreamt"}},
}


def vowel_groups(word: str) -> int:
    return len(re.findall(r"[aeiou]+", word))


def is_cvc(word: str) -> bool:
    """Ends consonant-vowel-consonant (not w, x, y): the final consonant doubles."""
    return (
        len(word) >= 3
        and word[-1] not in VOWELS | set("wxy")
        and word[-2] in VOWELS
        and word[-3] not in VOWELS
    )


def regular_forms(base: str) -> set[str]:
    """Every regular -ed spelling of [base]: +ed, +d after e, y to ied, and
    the consonant doubling (stop -> stopped, fuel -> fuelled, panic ->
    panicked, quiz -> quizzed). Generous: a form that is only a spelling
    variant of a regular one still counts as regular."""
    out = {regular_ed(base)}
    if len(base) >= 3 and base[-2] in VOWELS and base[-1] not in VOWELS | set("wxy"):
        out.add(base + base[-1] + "ed")
    if base.endswith("c"):
        out.add(base + "ked")
    if base.endswith("z") and base[-2:-1] in VOWELS:
        out.add(base + "zed")
    return out


def regular_ed(base: str) -> str:
    """The plain regular -ed form: +d after e, y to ied, else +ed."""
    if base.endswith("e"):
        return base + "d"
    if base.endswith("y") and base[-2:-1] not in VOWELS:
        return base[:-1] + "ied"
    return base + "ed"


def regularized(base: str) -> str:
    """The form a learner gets by regularising: the distractor for choice
    questions (go -> goed, stop -> stopped, cut -> cutted)."""
    if is_cvc(base) and vowel_groups(base) == 1:
        return base + base[-1] + "ed"
    return regular_ed(base)


def pattern_of(base: str, past: list[str], pp: list[str]) -> str:
    """AAA cut-cut-cut, ABB buy-bought-bought, ABA come-came-come, ABC
    go-went-gone, AAB beat-beat-beaten. ABB also covers spelling variants
    (learned / learnt): every participle is a past form."""
    p, q = set(past), set(pp)
    if (p | q) == {base}:
        return "AAA"
    if base in q and base not in p:
        return "ABA"
    if base in p and base not in q:
        return "AAB"
    if q <= p and q & p:
        return "ABB"
    return "ABC"


def primary(variants: list[str], other: list[str]) -> str:
    """The form shown first: a variant the other slot also has (learned, not
    learnt, in both slots; wound, not winded, for wind), else the first."""
    shared = [v for v in variants if v in other]
    return shared[0] if shared else variants[0]


class Candidate:
    """One irregular verb before its quizzes and examples are made."""

    def __init__(self, base: str, past: list[str], pp: list[str], zh: str,
                 cefr: str, rank: int):
        self.base = base
        self.past = past
        self.pp = pp
        self.zh = zh
        self.cefr = cefr
        self.rank = rank

    @property
    def past_primary(self) -> str:
        return primary(self.past, self.pp)

    @property
    def pp_primary(self) -> str:
        return primary(self.pp, self.past)

    @property
    def pattern(self) -> str:
        return pattern_of(self.base, self.past, self.pp)

    def variants(self, kind: str) -> list[str]:
        return self.past if kind == "past" else self.pp


def find_candidates(
    ecdict: dict[str, str],
    rank: dict[str, int],
    cefr: dict[str, str],
    forms: dict[str, dict[str, set[str]]],
    stats: Counter,
) -> list[Candidate]:
    out: list[Candidate] = []
    for base in sorted(forms):
        f = forms[base]
        if not (VARIANT_RE.match(base) and f["p"] | f["d"]):
            continue
        if base in ARCHAIC:
            stats["dropped: archaic or literary"] += 1
            continue
        translation = ecdict.get(base, "")
        if not translation or not is_verb(translation):
            stats["dropped: not a verb in ECDICT"] += 1
            continue
        zh = zh_meaning(translation)
        if not zh:
            stats["dropped: no Chinese meaning"] += 1
            continue
        past = sorted(f["p"])
        pp = sorted(f["d"])
        if not past or not pp:
            stats["dropped: past or participle missing"] += 1
            continue
        regular = regular_forms(base)
        if all(v in regular for v in past + pp):
            stats["dropped: regular"] += 1
            continue
        if base.endswith("ed") and base not in {"shed", "wed"} and all(
            v == base for v in past + pp
        ):
            # A participle used as a headword (thrilled, coveted), not a verb.
            stats["dropped: participle headword"] += 1
            continue
        out.append(
            Candidate(
                base,
                past,
                pp,
                zh,
                cefr.get(base, ""),
                rank.get(base, 0),
            )
        )
    stats["irregular verbs (before filters)"] = len(out)
    return out


def drop_rare(cands: list[Candidate], stats: Counter) -> list[Candidate]:
    kept = []
    for c in cands:
        if not c.cefr and (c.rank == 0 or c.rank > RARE_RANK):
            stats["dropped: no CEFR and rank > 20000 or unknown"] += 1
            continue
        kept.append(c)
    return kept


def drop_prefixed(cands: list[Candidate], stats: Counter) -> list[Candidate]:
    """Drops a prefixed duplicate (overtake over take) unless it is common."""
    by_base = {c.base: c for c in cands}
    kept = []
    for c in cands:
        dup = False
        for prefix in PREFIXES:
            if not c.base.startswith(prefix) or len(c.base) - len(prefix) < 2:
                continue
            stem = by_base.get(c.base[len(prefix):])
            if stem is None:
                continue
            if (
                c.past_primary == prefix + stem.past_primary
                and c.pp_primary == prefix + stem.pp_primary
            ):
                dup = True
                break
        if dup and not c.cefr and c.base not in KEEP_PREFIXED:
            stats["dropped: prefixed duplicate without CEFR"] += 1
            continue
        kept.append(c)
    return kept


def sort_key(c: Candidate) -> tuple:
    return (
        CEFR_ORDER.get(c.cefr, 99),
        c.rank if c.rank else 10**6,
        c.base,
    )


class Sentences:
    """Tatoeba sentences of one verb: where its forms occur and how."""

    def __init__(self, sents, index):
        self.sents = sents
        self.index = index

    def hits(self, c: Candidate, kind_of_token) -> list[tuple[int, list[tuple[int, str]]]]:
        """(sentence id, [(token index, form kind)]) for every sentence that
        holds one of the verb's forms."""
        words = set(c.past) | set(c.pp)
        sids: set[int] = set()
        for w in words:
            sids.update(self.index.get(w, []))
        out = []
        for sid in sorted(sids):
            toks = self.sents[sid].toks
            found = []
            for i, (tok, _, _) in enumerate(toks):
                if tok in words:
                    found.append((i, kind_of_token(c, toks, i)))
            if found:
                out.append((sid, found))
        return out


def kind_of_token(c: Candidate, toks, i: int) -> str:
    """'pp' after an auxiliary (have gone) or when only a participle form;
    'past' otherwise."""
    tok = toks[i][0]
    after_aux = i > 0 and toks[i - 1][0] in AUX
    if tok in c.pp and (after_aux or tok not in c.past):
        return "pp"
    return "past"


def aux_before(toks, i: int) -> str:
    return toks[i - 1][0] if i > 0 and toks[i - 1][0] in AUX else ""


def explanation_zh(c: Candidate, kind: str, answer: str, toks, i: int,
                   zh: str) -> str:
    if kind == "pp":
        aux = aux_before(toks, i)
        rule = (
            f"{aux} 后面用过去分词 {answer}" if aux else f"用过去分词 {answer}"
        )
    else:
        rule = f"用过去式 {answer}"
    return f"{rule}。句意：{zh}"


def same_word(a: str, b: str) -> bool:
    """Spelling variants of one word (learned / learnt, burned / burnt), not
    two different forms (was / were)."""
    return difflib.SequenceMatcher(None, a, b).ratio() >= 0.6


def sentence_quiz(c: Candidate, sents, sid: int, i: int, kind: str) -> dict:
    sent = sents[sid]
    tok, start, end = sent.toks[i]
    blank = sent.en[:start] + "___" + sent.en[end:]
    answer = tok
    accepted = sorted(
        {v for v in c.variants(kind) if same_word(v, answer)} | {answer}
    )
    return {
        "type": "sentence",
        "sentence": blank,
        "hint": c.base,
        "answer": answer,
        "accepted": accepted,
        "form": kind,
        "explanationZh": explanation_zh(
            c, kind, answer, sent.toks, i, sent.zh
        ),
    }


def make_quizzes(c: Candidate, sents, hits) -> tuple[list[dict], set[int]]:
    """Up to QUIZ_PER_VERB sentences where exactly one form occurs. Past and
    participle sentences are taken in turn, short sentences first, and a
    participle after an auxiliary first."""
    pools: dict[str, list[tuple[tuple, int, int]]] = {"past": [], "pp": []}
    for sid, found in hits:
        sent = sents[sid]
        if len(found) != 1:
            continue
        n = word_count(sent.en)
        if not (QUIZ_MIN <= n <= QUIZ_MAX) or not ends_naturally(sent.en):
            continue
        i, kind = found[0]
        aux = 0 if aux_before(sent.toks, i) else 1
        score = (aux, abs(n - 8))
        pools[kind].append((score, sid, i))
    for pool in pools.values():
        pool.sort()
    quizzes: list[dict] = []
    used: set[int] = set()
    taken: dict[str, int] = {"past": 0, "pp": 0}
    order = ["past", "pp"]
    while len(quizzes) < QUIZ_PER_VERB:
        progressed = False
        for kind in order:
            if len(quizzes) >= QUIZ_PER_VERB or taken[kind] >= QUIZ_PER_KIND:
                continue
            if taken[kind] >= len(pools[kind]):
                continue
            _, sid, i = pools[kind][taken[kind]]
            taken[kind] += 1
            progressed = True
            used.add(sid)
            quizzes.append(sentence_quiz(c, sents, sid, i, kind))
        if not progressed:
            break
    return quizzes, used


def make_examples(c: Candidate, sents, hits, used: set[int]) -> list[dict]:
    """One past and one participle example (Tatoeba, any count of forms)."""
    best: dict[str, tuple[tuple, int]] = {}
    for sid, found in hits:
        if sid in used:
            continue
        sent = sents[sid]
        n = word_count(sent.en)
        if not (EXAMPLE_MIN <= n <= EXAMPLE_MAX) or not ends_naturally(sent.en):
            continue
        i, kind = found[0]
        score = (abs(n - 9), sid)
        if kind not in best or score < best[kind][0]:
            best[kind] = (score, sid)
    out = []
    for kind in ("past", "pp"):
        if kind in best:
            sid = best[kind][1]
            used.add(sid)
            out.append(
                {
                    "en": sents[sid].en,
                    "zh": sents[sid].zh,
                    "form": kind,
                }
            )
    return out


def item_for(c: Candidate, sents, index, phonetics: dict[str, str]) -> dict:
    """The JSON object of one verb."""
    hits = Sentences(sents, index).hits(c, kind_of_token)
    quizzes, used = make_quizzes(c, sents, hits)
    examples = make_examples(c, sents, hits, used)
    phon: dict[str, str] = {}
    for key, word in (
        ("base", c.base),
        ("past", c.past_primary),
        ("pp", c.pp_primary),
    ):
        if word in phonetics:
            phon[key] = f"/{phonetics[word]}/"
    return {
        "id": c.base,
        "base": c.base,
        "past": c.past,
        "pastParticiple": c.pp,
        "phonetics": phon,
        "meaningZh": c.zh,
        "level": c.cefr,
        "pattern": c.pattern,
        "examples": examples,
        "quizzes": quizzes,
        "tags": ["不规则动词", c.pattern],
    }


def write_json(path: Path, items: list[dict]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    payload = {"source": "irregular_verbs", "items": items}
    with path.open("w", encoding="utf-8", newline="\n") as f:
        json.dump(payload, f, ensure_ascii=False, indent=1)
        f.write("\n")


def report(items: list[dict], stats: Counter) -> None:
    quizzes = [q for it in items for q in it["quizzes"]]
    print("== stats ==")
    for k in sorted(stats):
        print(f"{k}: {stats[k]}")
    print()
    print(f"verbs: {len(items)}")
    print("by pattern: " + ", ".join(
        f"{p} {n}" for p, n in sorted(Counter(i["pattern"] for i in items).items())
    ))
    print("by CEFR: " + ", ".join(
        f"{lv or '-'} {n}" for lv, n in sorted(Counter(i["level"] for i in items).items())
    ))
    print(f"with examples: {sum(1 for i in items if i['examples'])}")
    print(f"with phonetics (base): {sum(1 for i in items if 'base' in i['phonetics'])}")
    print(f"quizzes: {len(quizzes)} ({sum(1 for i in items if i['quizzes'])} verbs)")
    print("quiz forms: " + ", ".join(
        f"{k} {n}" for k, n in sorted(Counter(q['form'] for q in quizzes).items())
    ))


def main() -> int:
    stats: Counter = Counter()
    sents = load_tatoeba()
    stats["tatoeba simplified pairs"] = len(sents)
    index = build_index(sents)
    ecdict = load_ecdict()
    rank = load_ecdict_rank()
    cefr = load_cefr()
    phonetics = load_phonetics()
    forms = load_forms()
    stats["lemmas with past or participle forms"] = len(forms)

    cands = find_candidates(ecdict, rank, cefr, forms, stats)
    cands = drop_rare(cands, stats)
    cands = drop_prefixed(cands, stats)
    cands.sort(key=sort_key)
    stats["verbs kept"] = len(cands)

    items = [item_for(c, sents, index, phonetics) for c in cands]
    write_json(OUT_FILE, items)
    report(items, stats)
    return 0


if __name__ == "__main__":
    sys.exit(main())
