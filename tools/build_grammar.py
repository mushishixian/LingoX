#!/usr/bin/env python3
"""Build assets/grammar/grammar.json for the 语法 (grammar) practice page.

Output (UTF-8, LF, ensure_ascii=False, indent=1):
- assets/grammar/grammar.json   (source: grammar, version 1)

Inputs (all under the repo root):
- wordlists/07_grammar/languagetool_en_grammar.xml          LanguageTool rules (LGPL-2.1-or-later)
- wordlists/07_grammar/gec_targeted_corrections_esl.jsonl   GEC pairs, src/tgt (MIT)
- wordlists/07_grammar/blimp/*.jsonl                        BLiMP minimal pairs (CC BY 4.0)
- wordlists/07_grammar/english_5k.jsonl                     fill-in questions (Apache-2.0)
- wordlists/07_grammar/esl_grammar_error_patterns.csv       ESL error patterns (CC BY 4.0)
- assets/dict/ecdict_lite.tsv    ECDICT word list: key=[0] (lowercase), rank=[8]
- assets/dict/ecdict_forms.tsv   form<TAB>lemma<TAB>type (p past, d past participle,
                                 i -ing, 3 third-person -s, s plural, r comparative,
                                 t superlative)

Each item is one error (wrong sentence + corrected sentence). Most items also get a
fill-in blank (the corrected sentence with the changed span replaced by ___). Only
sentences whose words are all in ECDICT are kept, duplicates are removed across
sources (higher-priority source wins), and the output is interleaved round-robin
across topics so every topic is visible early on the practice page.
"""

from __future__ import annotations

import csv
import hashlib
import json
import os
import re
import sys
import xml.etree.ElementTree as ET
from collections import Counter, defaultdict
from difflib import SequenceMatcher
from pathlib import Path
from xml.sax.saxutils import escape

REPO = Path(__file__).resolve().parent.parent
GRAMMAR_DIR = REPO / "wordlists" / "07_grammar"
LT_XML = GRAMMAR_DIR / "languagetool_en_grammar.xml"
GEC_JSONL = GRAMMAR_DIR / "gec_targeted_corrections_esl.jsonl"
BLIMP_DIR = GRAMMAR_DIR / "blimp"
ENGLISH_5K = GRAMMAR_DIR / "english_5k.jsonl"
ESL_CSV = GRAMMAR_DIR / "esl_grammar_error_patterns.csv"
ECDICT_LITE = REPO / "assets" / "dict" / "ecdict_lite.tsv"
ECDICT_FORMS = REPO / "assets" / "dict" / "ecdict_forms.tsv"
OUT_FILE = REPO / "assets" / "grammar" / "grammar.json"

MAX_SPAN_TOKENS = 4
MIN_WORDS, MAX_WORDS = 3, 25
BLIMP_MAX_WORDS = 12
BLIMP_KEEP = 60
UNRANKED = 99999

SOURCES = [
    ("languagetool", "LanguageTool English grammar rules", "LGPL-2.1-or-later",
     "https://github.com/languagetool-org/languagetool"),
    ("gec-esl", "GEC targeted corrections (ESL)", "MIT",
     "https://huggingface.co/datasets/martinsr/gec-targeted-corrections-esl"),
    ("blimp", "BLiMP", "CC BY 4.0", "https://github.com/alexwarstadt/blimp"),
    ("english-5k", "English-5k", "Apache-2.0",
     "https://huggingface.co/datasets/Abhilash-AI-Lab/english-5k"),
    ("esl-patterns", "ESL grammar error patterns", "CC BY 4.0",
     "https://huggingface.co/datasets/theluckystrike/esl-grammar-error-patterns"),
]
# Source priority: earlier wins dedupe, and sorts first inside a topic.
PRIORITY = ["esl-patterns", "gec-esl", "languagetool", "english-5k", "blimp"]

TOPICS = [
  ("sva", "主谓一致", "谓语动词的单复数要和主语一致：第三人称单数主语（he/she/it、单数名词、each/every 修饰的名词）用 -s 形式和 is/was/has/does，复数主语用原形和 are/were/have/do。", ["主语和谓语之间隔着介词短语或从句时，谓语仍和中心名词一致：The list of items is long.", "there be 句型里，be 和后面的名词一致：There are two books."]),
  ("verb_form", "动词形式与时态", "助动词和情态动词后接动词原形；have/has/had 后接过去分词；be 后接 -ing（进行）或过去分词（被动）；时间状语决定时态。", ["can/must/should/will 后用原形：He can swim.", "完成时用过去分词：I have gone, she had sung.", "yesterday、last week 用过去时，tomorrow 用将来时。"]),
  ("nonfinite", "不定式与动名词", "有的动词后接 to do（want, decide, hope, plan, tend），有的接 doing（enjoy, avoid, finish, mind, suggest）；介词后用 doing；make/let 后接不带 to 的原形。", ["look forward to doing, be used to doing 里的 to 是介词。", "stop to do 停下来去做；stop doing 停止做。"]),
  ("article", "冠词", "单数可数名词前要有冠词或限定词；a 用在辅音音素前，an 用在元音音素前；特指或独一无二的事物用 the；泛指复数名词和不可数名词时一般不用冠词。", ["按读音选 a/an：an hour, a university。", "不可数名词前不用 a/an：some advice，不说 an advice。"]),
  ("noun_number", "名词的数与可数性", "advice、information、homework、furniture、equipment 等不可数名词没有复数，不和 a/an 连用；数词（大于一）和 these/those/many 后用复数名词。", ["不可数名词计数：a piece of advice, two pieces of furniture。", "不规则复数：child→children, foot→feet, person→people。"]),
  ("determiner", "限定词与数量词", "this/that 接单数名词，these/those 接复数名词；many/few/fewer 接可数名词，much/little/less 接不可数名词；each/every 接单数名词。", ["a few / a little 表示“有一些”，few / little 表示“几乎没有”。"]),
  ("pronoun", "代词", "作主语用主格（I/he/they），作宾语或在介词后用宾格（me/him/them）；主语和宾语是同一人时用反身代词；反身代词要和所指对象的人称、性别、数一致。", ["between you and me，不说 between you and I。", "its 是“它的”，it's = it is。"]),
  ("preposition", "介词与固定搭配", "很多形容词、动词、名词后有固定介词：interested in, married to, depend on, consequences of；时间介词：at + 钟点，on + 日期/星期，in + 月份/年份/季节。", ["for + 一段时间，since + 起始时间点。", "arrive at/in a place，不说 arrive to。"]),
  ("adj_adv", "形容词、副词与比较", "修饰动词、形容词用副词（run fast, extremely good），系动词（be, look, seem, feel）后用形容词；比较级不能叠用；比较用 than。", ["more better、most biggest 都是错的。", "fast、hard 本身就是副词，没有 fastly。"]),
  ("word_form", "词性误用", "名词、动词、形容词、副词的形式不能混用：动词不能直接当名词用，要用它的名词形式。", ["the announcement of the results，不说 the announce of。", "an installation，不说 an install（口语除外）。"]),
  ("word_order", "语序", "形容词放在名词前；频度副词放在实义动词前、be 动词后；间接疑问句用陈述语序；副词不放在动词和宾语之间。", ["I wonder where he is，不说 where is he。", "I like it very much，不说 I like very much it。"]),
  ("conditional", "条件句与虚拟语气", "真实条件：if 从句用一般现在时，主句用 will；与现在事实相反：if 从句用过去式（be 常用 were），主句用 would + 原形；与过去事实相反：if 从句用 had done，主句用 would have done。", ["if 从句里一般不用 will/would。"]),
  ("passive", "被动语态", "被动语态是 be + 过去分词；不及物动词（happen, occur, arrive, die）没有被动。", ["The window was broken，不说 was broke。", "It happened yesterday，不说 It was happened。"]),
  ("negation", "否定", "英语一句话里一般只用一个否定词：I don't know anything，不说 I don't know nothing；ever、any 等多用在否定句和疑问句里。", ["can't find anybody = can find nobody。"]),
  ("usage", "惯用表达", "固定短语和习语要按约定的写法；去掉冗余的词。", ["all of a sudden, in fact, to whom it may concern。", "free gift、return back 里的 free、back 是多余的。"]),
  ("sentence", "句子结构与从句", "英语句子要有主语（天气、时间用 it）；指人用 who，指物用 which/that；关系代词已作宾语时，从句里不再重复宾语。", ["It is raining，不说 Is raining。", "The book which I read，不说 The book which I read it。"]),
]
TOPIC_IDS = [t[0] for t in TOPICS]

ESL_SKIP_PATTERNS = ("Overuse", "Agent retained", "probability", "collective",
                     "Present perfect vs simple past", "Time-place",
                     "Defining vs non-defining", "among' vs 'between")
ESL_SKIP_CATEGORIES = {"word_choice_confusables"}
ESL_TOPIC = {
    "article_misuse": "article",
    "preposition_errors": "preposition",
    "passive_voice": "passive",
    "subject_verb_agreement": "sva",
    "tense_aspect": "verb_form",
    "word_order": "word_order",
    "countability": "noun_number",
    "modal_verbs": "verb_form",
    "conditional": "conditional",
    "relative_clauses": "sentence",
    "gerund_infinitive": "nonfinite",
}
GEC_TOPIC = {
    "Article": "article",
    "Double Negative": "negation",
    "Word Form": "adj_adv",
    "Tense": "verb_form",
    "Collocation": "usage",
    "Gerund/Infinitive": "nonfinite",
    "Conditional": "conditional",
    "Passive Voice": "passive",
    "Pronoun": "pronoun",
    "Subject": "sentence",
    "Comparative": "adj_adv",
    "Preposition": "preposition",
    "Noun Number": "noun_number",
}
E5K_TOPIC = {
    "subject-verb-agreement": "sva",
    "articles": "article",
    "prepositions": "preposition",
}
LT_CATEGORIES = {"GRAMMAR", "COLLOCATIONS", "NONSTANDARD_PHRASES"}
LT_OFF = {"off", "temp_off"}

E5K_SVA_RE = re.compile(r"Choose the correct verb form: '(.+)' \((\w+) / (\w+)\)")
E5K_ART_RE = re.compile(r"Fill in the blank with 'a' or 'an': (.+)$")
E5K_PREP_RE = re.compile(r"Fill in the correct preposition \(([^)]*)\): '(.+)'")

TOKEN_RE = re.compile(r"[A-Za-z]+(?:['’][A-Za-z]+)*|\d+(?:[.,]\d+)*|\S")
CONTRACTION_OK = {
    "can't", "won't", "don't", "doesn't", "didn't", "isn't", "aren't", "wasn't",
    "weren't", "haven't", "hasn't", "hadn't", "couldn't", "wouldn't", "shouldn't",
    "mustn't", "i'm", "i've", "i'll", "i'd", "let's",
}
BAD_SUBSTRINGS = ("http", "@", "www", "<", ">", "\\")

ARTICLES = {"a", "an", "the"}
PREPS = set("""about above across after against along among around at before behind
below beside between beyond by despite during except for from in inside into like near
of off on onto out outside over past since through throughout till to toward towards
under until up upon with within without""".split())
DETS = {"this", "that", "these", "those", "much", "many", "few", "fewer", "little", "less",
        "each", "every", "all", "some", "any", "another", "other", "others", "either",
        "neither", "both", "several", "enough", "lot", "lots"}
PRONOUNS = {"i", "me", "my", "mine", "myself", "you", "your", "yours", "yourself",
            "yourselves", "he", "him", "his", "himself", "she", "her", "hers", "herself",
            "it", "its", "itself", "we", "us", "our", "ours", "ourselves", "they", "them",
            "their", "theirs", "themselves", "who", "whom", "whose", "which", "one", "oneself"}
NEG = {"not", "n't", "no", "nothing", "nobody", "none", "never", "nowhere", "any",
       "anything", "anybody", "anyone", "ever", "anywhere", "nor", "hardly", "barely",
       "scarcely"}
AUX_PAIRS = {frozenset(p.split("/")) for p in (
    "is/are is/am am/are was/were has/have does/do doesn't/don't isn't/aren't "
    "wasn't/weren't hasn't/haven't").split()}
NUMBER_WORDS = {"one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
                "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen",
                "eighteen", "nineteen", "twenty"}
# Words before the changed span that make a noun (not a verb) the likely target.
NOUN_PREV = ({"a", "an", "the", "several", "many", "few", "fewer", "these", "those", "both",
              "various", "numerous", "of", "some", "all", "lot"} | NUMBER_WORDS)
# Do/modal/to words before the span: the changed word is a bare verb.
DO_MODAL_PREV = {"do", "does", "did", "don't", "doesn't", "didn't", "can", "could", "will",
                 "would", "shall", "should", "may", "might", "must", "to", "can't", "won't",
                 "couldn't", "wouldn't", "shouldn't"}
# Negation/adverbs skipped when looking back for the word before the span.
SKIP_BEFORE_SPAN = {"not", "never", "also", "always", "still", "just", "only", "really"}
# Quote pairs left empty by LanguageTool <match> parts, e.g. “” or ''.
UNRESOLVED_QUOTE_RE = re.compile(r"[“‘\"'][ \t]*[”’\"']")
BULLET_RE = re.compile(r"^[-*•]\s+")

# Filled by load_lexicon().
KNOWN: set[str] = set()
RANK: dict[str, int] = {}
FORMS: dict[str, set[tuple[str, str]]] = {}
PAST_LEMMAS: set[str] = set()


# ---------------------------------------------------------------- text helpers

def tokenize(s: str) -> list[tuple[str, int, int]]:
    return [(m.group(0), m.start(), m.end()) for m in TOKEN_RE.finditer(s)]


def norm_tok(t: str) -> str:
    return t.lower().replace("’", "'")


def is_word(t: str) -> bool:
    return any(ch.isalnum() for ch in t)


def normalise(s: str) -> str:
    return " ".join(s.split())


def word_count(s: str) -> int:
    return sum(1 for t, _, _ in tokenize(s) if is_word(t))


def load_lexicon() -> None:
    global KNOWN, RANK, FORMS, PAST_LEMMAS
    known: set[str] = set()
    rank: dict[str, int] = {}
    forms: dict[str, set[tuple[str, str]]] = defaultdict(set)
    past_lemmas: set[str] = set()
    with ECDICT_LITE.open(encoding="utf-8") as f:
        for line in f:
            cols = line.rstrip("\r\n").split("\t")
            key = cols[0].strip().lower()
            if not key:
                continue
            known.add(key)
            r = cols[8].strip() if len(cols) > 8 else ""
            if r.isdigit():
                rank[key] = min(int(r), rank.get(key, UNRANKED))
    with ECDICT_FORMS.open(encoding="utf-8") as f:
        for line in f:
            cols = line.rstrip("\r\n").split("\t")
            if len(cols) < 3:
                continue
            form, lemma, typ = cols[0].strip().lower(), cols[1].strip().lower(), cols[2].strip()
            if not form:
                continue
            known.add(form)
            forms[form].add((lemma, typ))
            if typ == "p":
                past_lemmas.add(lemma)
    KNOWN, RANK, FORMS, PAST_LEMMAS = known, rank, dict(forms), past_lemmas


def known_sentence(s: str) -> bool:
    for tok, _, _ in tokenize(s):
        if not tok[0].islower():  # capitalised, digits and punctuation are not checked
            continue
        t = norm_tok(tok)
        if "'" in t:
            if t.split("'")[0] in KNOWN or t in CONTRACTION_OK:
                continue
            return False
        if t not in KNOWN:
            return False
    return True


def clean_sentence(s: str) -> str:
    """Normalise whitespace and strip a leading list bullet (- , * , • )."""
    return normalise(BULLET_RE.sub("", normalise(s)))


def sentence_ok(s: str) -> bool:
    if not s or any(b in s.lower() for b in BAD_SUBSTRINGS):
        return False
    if not (s[0].isupper() or s[0].isdigit() or s[0] in "\"'“‘"):
        return False
    return MIN_WORDS <= word_count(s) <= MAX_WORDS and known_sentence(s)


# ---------------------------------------------------------------- diff

def diff_info(wrong: str, right: str) -> dict | None:
    """Diff two normalised sentences. None when the change is case/punctuation only."""
    wt, rt = tokenize(wrong), tokenize(right)
    wl = [norm_tok(t) for t, _, _ in wt]
    rl = [norm_tok(t) for t, _, _ in rt]
    ops = [op for op in SequenceMatcher(None, wl, rl, autojunk=False).get_opcodes()
           if op[0] != "equal"]
    if not ops:
        return None
    wc = [t for op in ops for t in wl[op[1]:op[2]] if is_word(t)]
    rc = [t for op in ops for t in rl[op[3]:op[4]] if is_word(t)]
    if not wc and not rc:
        return None
    k = ops[0][1] - 1
    while k >= 0 and wl[k] in SKIP_BEFORE_SPAN:
        k -= 1
    info = {
        "wc": wc, "rc": rc,
        "wspan": wl[ops[0][1]:ops[-1][2]], "rspan": rl[ops[0][3]:ops[-1][4]],
        "prev": wl[k] if k >= 0 else "",
        "blank": "", "answer": "", "wrongSpan": "",
    }
    if len(ops) != 1:
        return info
    _, i1, i2, j1, j2 = ops[0]
    if i1 == i2 or j1 == j2:  # pure insertion or deletion: widen by one token
        if i1 > 0 and is_word(wt[i1 - 1][0]):
            i1, j1 = i1 - 1, j1 - 1
        elif i2 < len(wt) and j2 < len(rt):
            i2, j2 = i2 + 1, j2 + 1
    if i1 == i2 or j1 == j2 or i2 - i1 > MAX_SPAN_TOKENS or j2 - j1 > MAX_SPAN_TOKENS:
        return info
    rs, re_ = rt[j1][1], rt[j2 - 1][2]
    answer = right[rs:re_]
    if not answer.strip():
        return info
    info["answer"] = answer
    info["wrongSpan"] = wrong[wt[i1][1]:wt[i2 - 1][2]]
    info["blank"] = right[:rs] + "___" + right[re_:]
    return info


APOS_RE = re.compile(r"['’](?:s\b)?")


def diff_cand(source: str, wrong: str, right: str) -> dict | None:
    wrong, right = clean_sentence(wrong), clean_sentence(right)
    if wrong == right or not sentence_ok(wrong) or not sentence_ok(right):
        return None
    if APOS_RE.sub("", wrong) == APOS_RE.sub("", right):  # only apostrophes or 's differ
        return None
    info = diff_info(wrong, right)
    if info is None:
        return None
    return {
        "source": source, "wrong": wrong, "right": right,
        "blank": info["blank"], "answer": info["answer"], "wrongSpan": info["wrongSpan"],
        "alternatives": [], "options": [], "note": "", "_info": info,
    }


# ---------------------------------------------------------------- classify (LanguageTool)

def token_known(t: str) -> bool:
    if t in KNOWN or t in CONTRACTION_OK:
        return True
    return "'" in t and t.split("'")[0] in KNOWN


def has_acronym(s: str) -> bool:
    return any(t.isalpha() and len(t) >= 2 and t.isupper() for t, _, _ in tokenize(s))


def is_verb_form(t: str) -> bool:
    return t in PAST_LEMMAS or any(ty == "i" for _, ty in FORMS.get(t, ()))


def classify(wc: list[str], rc: list[str], wspan: list[str], rspan: list[str],
             lt_category: str, prev: str = "") -> str | None:
    changed = set(wc) | set(rc)
    if sorted(wspan) == sorted(rspan) and wspan != rspan:
        return "word_order"
    if "to" in changed and any(is_verb_form(t) for t in changed):
        return "nonfinite"
    if changed <= ARTICLES:
        return "article"
    if changed <= PREPS:
        return "preposition"
    if changed <= PRONOUNS:
        return "pronoun"
    if changed <= DETS:
        return "determiner"
    if changed <= NEG:
        return "negation"
    if len(wc) == 1 and len(rc) == 1:
        w, r = wc[0], rc[0]
        if frozenset((w, r)) in AUX_PAIRS:
            return "sva"
        common = ({w} | {lem for lem, _ in FORMS.get(w, ())}) & \
                 ({r} | {lem for lem, _ in FORMS.get(r, ())})
        entries = FORMS.get(w, set()) | FORMS.get(r, set())

        def has(types: set[str]) -> bool:
            return any(ty in types and lem in common for lem, ty in entries)

        noun_context = prev in NOUN_PREV or bool(re.fullmatch(r"\d+(?:[.,]\d+)*", prev))
        if common and noun_context:  # singular/plural pair of one lemma after a noun cue
            return "noun_number"
        if common and prev in DO_MODAL_PREV:
            return "verb_form"
        if common:
            if has({"3"}):
                return "sva"
            if has({"s"}):
                return "noun_number"
            if has({"r", "t"}):
                return "adj_adv"
            if has({"p", "d", "i"}):
                return "verb_form"
        if w + "ly" == r or r + "ly" == w:
            return "adj_adv"
        if (not common and w in KNOWN and r in KNOWN
                and len(os.path.commonprefix([w, r])) >= 4 and abs(len(w) - len(r)) >= 2):
            return "word_form"
    if changed & {"more", "most"}:
        return "adj_adv"
    if lt_category in ("COLLOCATIONS", "NONSTANDARD_PHRASES"):
        # A changed word pair that looks like a spelling slip (batter/better) is not a usage item.
        if any(SequenceMatcher(None, a, b).ratio() >= 0.75 and a in KNOWN and b in KNOWN
               for a, b in zip(wc, rc)):
            return None
        return "usage"
    return None


# ---------------------------------------------------------------- loaders

def load_esl_patterns() -> list[dict]:
    with ESL_CSV.open(encoding="utf-8", newline="") as f:
        lines = [line for line in f if not line.startswith("#")]
    out = []
    for row in csv.reader(lines):
        if len(row) != 8:
            continue
        error_id, category, _, pattern, wrong_s, right_s, explanation, _ = (x.strip() for x in row)
        if any(p in pattern for p in ESL_SKIP_PATTERNS) or category in ESL_SKIP_CATEGORIES:
            continue
        if category == "word_order" and "Subject omission" in pattern:
            topic = "sentence"
        else:
            topic = ESL_TOPIC.get(category)
        if not topic:
            continue
        right_s = re.sub(r"\s*\(or[^()]*\)\s*$", "", right_s)
        # Drop CSV fragments: the pair must look like a sentence pair, not a clause pair.
        if (SequenceMatcher(None, wrong_s.lower(), right_s.lower()).ratio() < 0.6
                or not right_s.endswith((".", "?", "!"))
                or not wrong_s.endswith((".", "?", "!"))):
            continue
        c = diff_cand("esl-patterns", wrong_s, right_s)
        if c:
            c.update(topic=topic, note=normalise(explanation))
            out.append(c)
    return out


def load_gec() -> list[dict]:
    out = []
    with GEC_JSONL.open(encoding="utf-8") as f:
        for line in f:
            if not line.strip():
                continue
            row = json.loads(line)
            src, tgt = row.get("src", ""), row.get("tgt", "")
            cat = row.get("category", "")
            if row.get("pattern_id") == "no_change_needed":
                continue
            if normalise(src) == normalise(tgt) and cat == "Vocabulary":
                continue
            topic = GEC_TOPIC.get(cat)
            if not topic:
                continue
            c = diff_cand("gec-esl", src, tgt)
            if c:
                c["topic"] = topic
                out.append(c)
    return out


def blimp_topic(uid: str) -> str | None:
    if uid.startswith("determiner_noun_agreement"):
        return "determiner"
    if "subject_verb_agreement" in uid or uid == "distractor_agreement_relational_noun":
        return "sva"
    if uid.startswith("anaphor_") or uid == "principle_A_case_1":
        return "pronoun"
    if uid.startswith("irregular_past_participle_"):
        return "verb_form"
    return None


def load_blimp() -> list[dict]:
    out = []
    for path in sorted(BLIMP_DIR.glob("*.jsonl")):
        keyed = []
        for line in path.read_text(encoding="utf-8").splitlines():
            if not line.strip():
                continue
            row = json.loads(line)
            topic = blimp_topic(row.get("UID", ""))
            good = normalise(row.get("sentence_good", ""))
            if not topic or word_count(good) > BLIMP_MAX_WORDS:
                continue
            c = diff_cand("blimp", row.get("sentence_bad", ""), good)
            if not c:
                continue
            c["topic"] = topic
            words = [norm_tok(t) for t, _, _ in tokenize(good) if is_word(t)]
            key = (max((RANK.get(w, UNRANKED) for w in words), default=0), len(words))
            keyed.append((key, c))
        keyed.sort(key=lambda kc: kc[0])
        for _, c in keyed:
            c["cap"] = (path.stem, BLIMP_KEEP)
            out.append(c)
    return out


def load_english_5k() -> list[dict]:
    out = []
    for line in ENGLISH_5K.read_text(encoding="utf-8").splitlines():
        if not line.strip():
            continue
        row = json.loads(line)
        src_topic = row.get("topic", "")
        topic = E5K_TOPIC.get(src_topic)
        if not topic:
            continue
        q = row.get("question", "")
        if topic == "sva":
            m = E5K_SVA_RE.search(q)
            if not m:
                continue
            sentence, opts = m.group(1), [m.group(2), m.group(3)]
        elif topic == "article":
            m = E5K_ART_RE.search(q)
            if not m:
                continue
            sentence, opts = m.group(1), ["a", "an"]
        else:
            m = E5K_PREP_RE.search(q)
            if not m:
                continue
            sentence, opts = m.group(2), [o.strip() for o in m.group(1).split("/")]
        sentence = clean_sentence(sentence)
        answer = normalise(row.get("answer", ""))
        opts = [o for o in opts if o.lower() in KNOWN]
        if "___" not in sentence or len(opts) < 2 or answer not in opts:
            continue
        other = next(o for o in opts if o != answer)
        right = normalise(sentence.replace("___", answer, 1))
        wrong = normalise(sentence.replace("___", other, 1))
        if not (sentence_ok(wrong) and sentence_ok(right)):
            continue
        out.append({
            "source": "english-5k", "topic": topic, "wrong": wrong, "right": right,
            "blank": sentence, "answer": answer, "wrongSpan": other,
            "alternatives": [], "options": opts,
            "note": "" if topic == "preposition" else normalise(row.get("reasoning", "")),
        })
    return out


ENTITY_DECL_RE = re.compile(r"""<!ENTITY\s+(\S+)\s+(?:"([^"]*)"|'([^']*)')\s*>""")
DOCTYPE_RE = re.compile(r"<!DOCTYPE\b.*?\]>", re.S)
ENTITY_REF_RE = re.compile(r"&([A-Za-z_][\w.\-]*);")
BUILTIN_ENTITIES = {"amp", "lt", "gt", "quot", "apos"}


def message_text(msg: ET.Element) -> str:
    parts = [msg.text or ""]
    for child in msg:
        inner = "".join(child.itertext())
        if child.tag == "suggestion":
            inner = f"“{inner}”"
        parts.append(inner)
        parts.append(child.tail or "")
    return normalise("".join(parts))


def parse_languagetool_xml() -> ET.Element:
    raw = LT_XML.read_bytes().decode("utf-8-sig")
    declared = {m.group(1): (m.group(2) if m.group(2) is not None else m.group(3))
                for m in ENTITY_DECL_RE.finditer(raw)}
    body = DOCTYPE_RE.sub("", raw, count=1)

    def repl(m: re.Match) -> str:
        name = m.group(1)
        if name in BUILTIN_ENTITIES:
            return m.group(0)
        return escape(declared.get(name, ""), {'"': "&quot;"})

    body = ENTITY_REF_RE.sub(repl, body)
    return ET.fromstring(body.encode("utf-8"))


def load_languagetool(stats: Counter) -> list[dict]:
    root = parse_languagetool_xml()
    parent = {child: p for p in root.iter() for child in p}
    out = []
    for cat in root.iter("category"):
        cat_id = cat.get("id", "")
        if cat_id not in LT_CATEGORIES:
            continue
        for rule in cat.iter("rule"):
            group = parent.get(rule)
            if group is not None and group.tag != "rulegroup":
                group = None
            if rule.get("default") in LT_OFF or (group is not None and group.get("default") in LT_OFF):
                continue
            rid = rule.get("id") or ""
            gid = (group.get("id") or "") if group is not None else ""
            if any(k in rid or k in gid for k in ("HYPHEN", "COMPOUND")):
                continue
            msg = rule.find("message")
            if msg is None and group is not None:
                msg = group.find("message")
            note = ""
            if msg is not None:
                note = message_text(msg)
                if "\\" in note:
                    note = ""
            # Unresolved <match> parts leave empty quotes in the message: drop the note only.
            if UNRESOLVED_QUOTE_RE.search(note) or "''" in note:
                stats["LT notes dropped (unresolved quotes)"] += 1
                note = ""
            for ex in rule.iter("example"):
                correction = ex.get("correction", "")
                markers = ex.findall("marker")
                if not correction or len(markers) != 1:
                    continue
                marker = markers[0]
                before = ex.text or ""
                marked = "".join(marker.itertext())
                after = marker.tail or ""
                corrections = correction.split("|")
                first = corrections[0]
                if "\\" in first or "…" in first or "..." in first:
                    continue
                c = diff_cand("languagetool", before + marked + after, before + first + after)
                if not c:
                    continue
                info = c["_info"]
                if not all(token_known(t) for t in info["wc"] + info["rc"]):
                    stats["LT dropped (word not in ECDICT)"] += 1
                    continue
                if has_acronym(c["answer"]):
                    stats["LT dropped (all-caps answer)"] += 1
                    continue
                topic = classify(info["wc"], info["rc"], info["wspan"], info["rspan"],
                                 cat_id, info["prev"])
                if not topic:
                    stats["LT examples dropped by classify"] += 1
                    continue
                c["topic"] = topic
                c["note"] = note
                if c["blank"]:
                    prefix, suffix = c["blank"].split("___")
                    for alt_c in corrections[1:]:
                        if not alt_c or "\\" in alt_c:
                            continue
                        full = normalise(before + alt_c + after)
                        if (full.startswith(prefix) and full.endswith(suffix)
                                and len(full) > len(prefix) + len(suffix)):
                            alt = full[len(prefix):len(full) - len(suffix)]
                            if alt != c["answer"] and alt not in c["alternatives"]:
                                c["alternatives"].append(alt)
                out.append(c)
    return out


# ---------------------------------------------------------------- output

def to_item(c: dict) -> dict:
    key = f"{c['wrong']}|{c['right']}"
    item = {
        "id": f"{c['source']}-{hashlib.sha1(key.encode('utf-8')).hexdigest()[:10]}",
        "topic": c["topic"], "source": c["source"],
        "wrong": c["wrong"], "right": c["right"],
    }
    for k in ("blank", "answer", "wrongSpan", "alternatives", "options", "note"):
        if c.get(k):
            item[k] = c[k]
    return item


def round_robin(buckets: dict[str, list[dict]]) -> list[dict]:
    lists = []
    for tid in TOPIC_IDS:
        cands = sorted(buckets.get(tid, []),
                       key=lambda c: (PRIORITY.index(c["source"]), word_count(c["right"])))
        lists.append(cands)
    ordered = []
    for i in range(max((len(lst) for lst in lists), default=0)):
        for lst in lists:
            if i < len(lst):
                ordered.append(to_item(lst[i]))
    return ordered


def write_json(items: list[dict]) -> None:
    payload = {
        "source": "grammar",
        "version": 1,
        "sources": [{"id": sid, "name": name, "license": lic, "url": url}
                    for sid, name, lic, url in SOURCES],
        "topics": [{"id": tid, "nameZh": name, "summaryZh": summary, "tipsZh": tips}
                   for tid, name, summary, tips in TOPICS],
        "items": items,
    }
    OUT_FILE.parent.mkdir(parents=True, exist_ok=True)
    with OUT_FILE.open("w", encoding="utf-8", newline="\n") as f:
        json.dump(payload, f, ensure_ascii=False, indent=1)
        f.write("\n")


def report(items: list[dict], stats: Counter) -> None:
    counts = Counter((it["topic"], it["source"]) for it in items)
    print(f"total items: {len(items)}")
    print(f"items with a blank: {sum(1 for it in items if it.get('blank'))}")
    print(f"LT examples dropped by classify: {stats['LT examples dropped by classify']}")
    print(f"duplicates removed: {stats['duplicates']}")
    print(f"LT notes dropped (unresolved quotes): {stats['LT notes dropped (unresolved quotes)']}")
    print(f"LT dropped (word not in ECDICT): {stats['LT dropped (word not in ECDICT)']}")
    print(f"LT dropped (all-caps answer): {stats['LT dropped (all-caps answer)']}")
    print()
    head = f"{'topic':<14}" + "".join(f"{s:>14}" for s in PRIORITY) + f"{'total':>8}"
    print(head)
    print("-" * len(head))
    for tid in TOPIC_IDS:
        row = [counts[(tid, s)] for s in PRIORITY]
        print(f"{tid:<14}" + "".join(f"{n:>14}" for n in row) + f"{sum(row):>8}")
    totals = [sum(counts[(t, s)] for t in TOPIC_IDS) for s in PRIORITY]
    print("-" * len(head))
    print(f"{'total':<14}" + "".join(f"{n:>14}" for n in totals) + f"{sum(totals):>8}")
    print()
    print(f"file size: {OUT_FILE.stat().st_size} bytes ({OUT_FILE})")


def main() -> int:
    load_lexicon()
    stats: Counter = Counter()
    loaders = [
        ("esl-patterns", load_esl_patterns),
        ("gec-esl", load_gec),
        ("languagetool", lambda: load_languagetool(stats)),
        ("english-5k", load_english_5k),
        ("blimp", load_blimp),
    ]
    seen_right: set[str] = set()
    seen_wrong: set[str] = set()
    cap_counts: Counter = Counter()
    buckets: dict[str, list[dict]] = defaultdict(list)
    for source, loader in loaders:
        cands = loader()
        stats[f"{source} candidates"] = len(cands)
        for c in cands:
            if c["right"].lower() in seen_right or c["wrong"].lower() in seen_wrong:
                stats["duplicates"] += 1
                continue
            cap = c.get("cap")
            if cap and cap_counts[cap[0]] >= cap[1]:
                continue
            if cap:
                cap_counts[cap[0]] += 1
            seen_right.add(c["right"].lower())
            seen_wrong.add(c["wrong"].lower())
            buckets[c["topic"]].append(c)

    items = round_robin(buckets)
    write_json(items)
    report(items, stats)
    return 0


if __name__ == "__main__":
    sys.exit(main())
