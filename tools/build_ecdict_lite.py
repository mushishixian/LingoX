#!/usr/bin/env python3
"""Build the offline ECDICT assets used by the app.

Usage:
    python3 -I tools/build_ecdict_lite.py <path/to/ecdict.csv>

Writes (relative to the repository root):
    assets/dict/ecdict_lite.tsv     one entry per line, sorted by key
    assets/dict/ecdict_forms.tsv    inflection index: form, lemma, type
    assets/dict/LICENSE_ECDICT.txt  MIT licence of ECDICT plus source line

Source: https://github.com/skywind3000/ECDICT (MIT licence, Copyright (c) 2025 Linwei)
"""

import csv
import os
import re
import sys

MAX_LITE_BYTES = 8_000_000
# Component rank limits for phrases, tightened in order until the file fits the size cap.
PHRASE_RANK_LIMITS = (10000, 6000, 3000, 2000, 1500)
# Phrases the app must always find; exempt from the rank limits (e.g. 'spite' has rank 4179).
REQUIRED_PHRASES = ('take off', 'give up', 'look forward to', 'in spite of', 'as well as', 'run out of')
SINGLE_RANK_LIMIT = 60000
PHRASE_COMPONENT_RANK_LIMIT = 10000
FORM_TYPES = ('p', 'd', 'i', '3', 'r', 't', 's')
WORD_RE = re.compile(r"^[A-Za-z][A-Za-z'\-. ]*$")
NET_PREFIX = '[网络]'
LITERAL_NL = '\\n'
SOURCE_URL = 'https://github.com/skywind3000/ECDICT'

LICENSE_TEXT = """MIT License

Copyright (c) 2025 Linwei

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
"""


def clean_field(value):
    """Make a value safe for one TSV field: single line, no tabs."""
    return ' '.join(value.replace('\r', ' ').replace('\n', ' ').replace('\t', ' ').split())


def normalise_phonetic(value):
    return clean_field(value.replace('ә', 'ə'))


def min_rank(frq, bnc):
    ranks = [r for r in (frq, bnc) if r > 0]
    return min(ranks) if ranks else 0


def clean_translation(raw):
    """Return the translation with lines joined by a literal \\n, or '' if empty."""
    # Real and literal (backslash) CR/LF sequences all become the line separator.
    text = raw.replace('\r\n', '\n').replace('\r', '\n').replace('\n', LITERAL_NL)
    text = text.replace('\\r' + LITERAL_NL, LITERAL_NL).replace('\\r', LITERAL_NL)
    text = text.replace('\t', ' ')
    lines = [line.strip() for line in text.split(LITERAL_NL)]
    lines = [line for line in lines if line]
    if len(lines) > 1:
        lines = [line for line in lines if not line.startswith(NET_PREFIX)] or lines
    return LITERAL_NL.join(lines)


def parse_exchange(exchange):
    items = []
    for part in exchange.split('/'):
        if ':' in part:
            code, value = part.split(':', 1)
            value = value.strip().lower()
            if code and value:
                items.append((code.strip(), value))
    return items


def load_rows(csv_path):
    csv.field_size_limit(2 ** 31 - 1)
    rows = []
    with open(csv_path, encoding='utf-8', newline='') as handle:
        for row in csv.DictReader(handle):
            rows.append(row)
    return rows


def build(csv_path):
    rows = load_rows(csv_path)
    print(f'source rows: {len(rows)}')

    # Pass 1: normalised candidate rows that have a usable word and translation.
    candidates = []
    single_rank = {}  # lower-cased single word -> min non-zero rank (0 = unknown)
    for row in rows:
        word = ' '.join(row['word'].split())
        if not WORD_RE.match(word):
            continue
        translation = clean_translation(row['translation'])
        if not translation:
            continue
        rank = min_rank(int(row['frq'] or 0), int(row['bnc'] or 0))
        is_single = ' ' not in word
        if is_single:
            key = word.lower()
            known = single_rank.get(key, 0)
            if rank and (not known or rank < known):
                single_rank[key] = rank
            elif key not in single_rank:
                single_rank[key] = 0
        candidates.append({
            'word': word,
            'key': word.lower(),
            'phonetic': normalise_phonetic(row['phonetic']),
            'translation': translation,
            'tags': clean_field(row['tag']),
            'exchange': clean_field(row['exchange']),
            'collins': int(row['collins'] or 0),
            'oxford': 1 if (row['oxford'] or '').strip() == '1' else 0,
            'rank': rank,
            'single': is_single,
        })
    print(f'candidates matching word/translation rules: {len(candidates)}')

    singles = [c for c in candidates if c['single'] and (
        0 < c['rank'] <= SINGLE_RANK_LIMIT or c['collins'] > 0 or c['oxford'] == 1 or c['tags'])]
    single_keys = {c['key'] for c in singles}
    print(f'single words selected: {len(singles)}')

    phrase_pool = []
    for c in candidates:
        if c['single']:
            continue
        tokens = c['word'].split()
        if not 2 <= len(tokens) <= 3:
            continue
        if tokens[0].lower() in ('a', 'an', 'the'):
            continue
        if c['translation'].startswith(NET_PREFIX):
            continue
        comp_ranks = [single_rank.get(t.lower(), 0) for t in tokens]
        if not all(0 < r for r in comp_ranks):
            continue
        phrase_pool.append((c, max(comp_ranks)))
    print(f'phrase candidates (before rank limit): {len(phrase_pool)}')

    def render(selected):
        """Return (tsv_text, forms_text) for the given selected rows."""
        best = {}
        for c in selected:
            current = best.get(c['key'])
            score = (bool(c['phonetic']), bool(c['tags']),
                     -(c['rank'] or 10 ** 9), len(c['translation']))
            if current is None or score > current[0]:
                best[c['key']] = (score, c)
        entries = sorted(best.values(), key=lambda item: item[1]['key'].encode('utf-8'))
        lines = []
        for _, c in entries:
            lines.append('\t'.join([
                c['key'], clean_field(c['word']), c['phonetic'], c['translation'],
                c['tags'], c['exchange'], str(c['collins']), str(c['oxford']), str(c['rank']),
            ]))
        tsv = '\n'.join(lines) + '\n'

        keys = {key for key in best}
        forms = set()
        for _, c in entries:
            if not c['single']:
                continue
            zero = one = None
            for code, value in parse_exchange(c['exchange']):
                if code in FORM_TYPES and value != c['key'] and value.isascii():
                    forms.add((value, c['key'], code))
                elif code == '0':
                    zero = value
                elif code == '1':
                    one = value
            if zero and one in FORM_TYPES and zero != c['key']:
                forms.add((c['key'], zero, one))
        form_lines = [f'{form}\t{lemma}\t{code}' for form, lemma, code in
                      sorted(forms, key=lambda item: (item[0].encode(), item[1].encode(), item[2]))]
        forms_text = '\n'.join(form_lines) + '\n'
        return tsv, forms_text, keys

    chosen = None
    for limit in PHRASE_RANK_LIMITS:
        phrases = [c for c, comp in phrase_pool
                   if comp <= limit or c['key'] in REQUIRED_PHRASES]
        tsv, forms_text, keys = render(singles + phrases)
        size = len(tsv.encode('utf-8'))
        print(f'phrase component rank <= {limit}: {len(phrases)} phrases, lite size {size} bytes')
        chosen = (tsv, forms_text, keys, phrases)
        if size <= MAX_LITE_BYTES:
            break
    tsv, forms_text, keys, phrases = chosen
    size = len(tsv.encode('utf-8'))
    if size > MAX_LITE_BYTES:
        raise SystemExit(f'ecdict_lite.tsv is {size} bytes, over the 8 MB limit')

    for required in REQUIRED_PHRASES:
        if required not in keys:
            raise SystemExit(f'required entry missing: {required!r}')

    repo_root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    out_dir = os.path.join(repo_root, 'assets', 'dict')
    os.makedirs(out_dir, exist_ok=True)
    lite_path = os.path.join(out_dir, 'ecdict_lite.tsv')
    forms_path = os.path.join(out_dir, 'ecdict_forms.tsv')
    license_path = os.path.join(out_dir, 'LICENSE_ECDICT.txt')
    with open(lite_path, 'w', encoding='utf-8', newline='\n') as handle:
        handle.write(tsv)
    with open(forms_path, 'w', encoding='utf-8', newline='\n') as handle:
        handle.write(forms_text)
    with open(license_path, 'w', encoding='utf-8', newline='\n') as handle:
        handle.write(LICENSE_TEXT + f'\nSource: {SOURCE_URL}\n')

    entry_count = tsv.count('\n')
    form_count = forms_text.count('\n')
    print(f'entries: {entry_count} (single: {len(singles)}, phrases: {len(phrases)})')
    print(f'forms: {form_count}')
    for path in (lite_path, forms_path, license_path):
        print(f'{os.path.relpath(path, repo_root)}: {os.path.getsize(path)} bytes')


def main(argv):
    if len(argv) != 2:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    build(argv[1])
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
