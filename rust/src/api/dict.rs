//! Offline dictionary lookup over the ECDICT-lite TSV assets, mirroring
//! the Dart `OfflineDictionary` semantics: byte buffers with line-start
//! indexes, binary search by key, only the matched line is decoded.
//! Stored-example merging and practice resources stay in Dart (they are
//! device-local state); this returns the TSV entry plus its extras with
//! confusable Chinese glosses resolved.

use anyhow::Result;
use serde::Serialize;
use std::collections::HashMap;
use std::sync::{LazyLock, Mutex};

struct LineIndex {
    bytes: Vec<u8>,
    starts: Vec<u32>,
}

impl LineIndex {
    fn new(bytes: Vec<u8>) -> Self {
        let mut starts = Vec::new();
        let mut pos = 0usize;
        while pos < bytes.len() {
            let nl = bytes[pos..]
                .iter()
                .position(|&b| b == b'\n')
                .map(|i| pos + i)
                .unwrap_or(bytes.len());
            if nl > pos {
                starts.push(pos as u32);
            }
            pos = nl + 1;
        }
        LineIndex { bytes, starts }
    }

    fn key_of(&self, start: usize) -> &[u8] {
        let mut end = start;
        while end < self.bytes.len() && self.bytes[end] != b'\t' && self.bytes[end] != b'\n' {
            end += 1;
        }
        &self.bytes[start..end]
    }

    fn find(&self, key: &[u8]) -> Option<usize> {
        let mut lo = 0usize;
        let mut hi = self.starts.len();
        while lo < hi {
            let mid = (lo + hi) / 2;
            let line_key = self.key_of(self.starts[mid] as usize);
            if line_key < key {
                lo = mid + 1;
            } else {
                hi = mid;
            }
        }
        if lo < self.starts.len() && self.key_of(self.starts[lo] as usize) == key {
            Some(lo)
        } else {
            None
        }
    }

    fn line_at(&self, index: usize) -> String {
        let start = self.starts[index] as usize;
        let mut end = start;
        while end < self.bytes.len() && self.bytes[end] != b'\n' {
            end += 1;
        }
        if end > start && self.bytes[end - 1] == b'\r' {
            end -= 1;
        }
        String::from_utf8_lossy(&self.bytes[start..end]).into_owned()
    }
}

struct DictIndexes {
    entries: LineIndex,
    forms: LineIndex,
    extras: Option<LineIndex>,
    phrasal_forms: Option<LineIndex>,
}

static DICT: LazyLock<Mutex<Option<DictIndexes>>> = LazyLock::new(|| Mutex::new(None));

#[derive(Serialize, Clone)]
pub struct SenseJson {
    pub pos: String,
    pub meaning: String,
}

#[derive(Serialize, Clone)]
pub struct ConfusableJson {
    pub word: String,
    pub hint: String,
    pub zh: String,
}

#[derive(Serialize, Clone)]
pub struct ExampleJson {
    pub en: String,
    pub zh: String,
}

#[derive(Serialize, Clone)]
pub struct ExtrasJson {
    pub countability: String,
    pub cefr: String,
    #[serde(rename = "variantType")]
    pub variant_type: String,
    #[serde(rename = "variantWord")]
    pub variant_word: String,
    pub confusables: Vec<ConfusableJson>,
    pub collocations: Vec<String>,
    pub synonyms: Vec<String>,
    pub antonyms: Vec<String>,
    pub family: Vec<String>,
    pub examples: Vec<ExampleJson>,
    #[serde(rename = "phrasalMeaning")]
    pub phrasal_meaning: String,
    #[serde(rename = "phrasalExample")]
    pub phrasal_example: String,
}

impl ExtrasJson {
    fn is_empty(&self) -> bool {
        self.countability.is_empty()
            && self.cefr.is_empty()
            && self.variant_word.is_empty()
            && self.confusables.is_empty()
            && self.collocations.is_empty()
            && self.synonyms.is_empty()
            && self.antonyms.is_empty()
            && self.family.is_empty()
            && self.examples.is_empty()
            && self.phrasal_meaning.is_empty()
            && self.phrasal_example.is_empty()
    }
}

#[derive(Serialize, Clone)]
pub struct EntryJson {
    pub word: String,
    pub phonetic: String,
    pub senses: Vec<SenseJson>,
    pub tags: Vec<String>,
    pub collins: i64,
    #[serde(rename = "oxford3000")]
    pub oxford3000: bool,
    pub rank: i64,
    pub forms: HashMap<String, String>,
    pub extras: Option<ExtrasJson>,
}

#[derive(Serialize)]
pub struct LookupJson {
    pub query: String,
    #[serde(rename = "inflectionNote")]
    pub inflection_note: Option<String>,
    pub entry: EntryJson,
}

const FORM_LABELS: &[(&str, &str)] = &[
    ("p", "过去式"),
    ("d", "过去分词"),
    ("i", "现在分词"),
    ("3", "第三人称单数"),
    ("r", "比较级"),
    ("t", "最高级"),
    ("s", "复数"),
];

const TAG_LABELS: &[(&str, &str)] = &[
    ("zk", "中考"),
    ("gk", "高考"),
    ("cet4", "四级"),
    ("cet6", "六级"),
    ("ky", "考研"),
    ("toefl", "托福"),
    ("ielts", "雅思"),
    ("gre", "GRE"),
];

pub async fn dict_init(
    entries: Vec<u8>,
    forms: Vec<u8>,
    extras: Vec<u8>,
    phrasal: Vec<u8>,
) -> Result<()> {
    let indexes = DictIndexes {
        entries: LineIndex::new(entries),
        forms: LineIndex::new(forms),
        extras: if extras.is_empty() {
            None
        } else {
            Some(LineIndex::new(extras))
        },
        phrasal_forms: if phrasal.is_empty() {
            None
        } else {
            Some(LineIndex::new(phrasal))
        },
    };
    let mut guard = DICT.lock().map_err(|e| anyhow::anyhow!("dict mutex poisoned: {e}"))?;
    *guard = Some(indexes);
    Ok(())
}

pub async fn dict_lookup(text: String) -> Result<Option<String>> {
    let guard = DICT.lock().map_err(|e| anyhow::anyhow!("dict mutex poisoned: {e}"))?;
    let Some(dict) = guard.as_ref() else {
        return Ok(None);
    };
    let result = lookup(dict, &text);
    Ok(result.map(|l| serde_json::to_string(&l).unwrap_or_default()))
}

fn collapse(text: &str) -> String {
    text.split_whitespace().collect::<Vec<_>>().join(" ")
}

fn strip_edges(text: &str) -> &str {
    text.trim_matches(|c: char| " .,;:!?\"'()[]".contains(c))
}

fn looks_like_english_term(key: &str) -> bool {
    let mut chars = key.chars();
    match chars.next() {
        Some(c) if c.is_ascii_alphabetic() => {}
        _ => return false,
    }
    if key.chars().count() > 41 {
        return false;
    }
    if !key
        .chars()
        .all(|c| c.is_ascii_alphabetic() || matches!(c, '\'' | '-' | '.' | ' '))
    {
        return false;
    }
    key.split_whitespace().count() <= 4
}

fn split_pipe(raw: &str) -> Vec<String> {
    if raw.is_empty() {
        return Vec::new();
    }
    raw.split('|')
        .filter(|s| !s.is_empty())
        .map(|s| s.to_string())
        .collect()
}

fn parse_senses(translation: &str) -> Vec<SenseJson> {
    let mut senses = Vec::new();
    for raw in translation.split("\\n") {
        let mut line = raw.trim();
        if line.is_empty() {
            continue;
        }
        let mut pos = String::new();
        // ^([a-z]+\.)\s*
        let lower_len = line
            .chars()
            .take_while(|c| c.is_ascii_lowercase())
            .map(|c| c.len_utf8())
            .sum::<usize>();
        if lower_len > 0 && line[lower_len..].starts_with('.') {
            pos = line[..lower_len + 1].to_string();
            if pos == "a." {
                pos = "adj.".to_string();
            }
            line = line[lower_len + 1..].trim_start();
        }
        let meaning = line.trim();
        if meaning.is_empty() {
            continue;
        }
        senses.push(SenseJson {
            pos,
            meaning: meaning.to_string(),
        });
    }
    senses
}

fn parse_exchange(exchange: &str) -> HashMap<String, String> {
    let mut by_code: HashMap<String, String> = HashMap::new();
    for item in exchange.split('/') {
        if let Some(colon) = item.find(':') {
            if colon > 0 {
                by_code.insert(
                    item[..colon].to_string(),
                    item[colon + 1..].to_string(),
                );
            }
        }
    }
    let mut forms = HashMap::new();
    for (code, label) in FORM_LABELS {
        if let Some(v) = by_code.get(*code) {
            if !v.is_empty() {
                forms.insert(label.to_string(), v.clone());
            }
        }
    }
    forms
}

fn parse_entry(line: &str) -> Option<EntryJson> {
    let fields: Vec<&str> = line.split('\t').collect();
    if fields.len() < 9 {
        return None;
    }
    let tag_codes: std::collections::HashSet<&str> =
        fields[4].split(' ').filter(|t| !t.is_empty()).collect();
    Some(EntryJson {
        word: fields[1].to_string(),
        phonetic: fields[2].to_string(),
        senses: parse_senses(fields[3]),
        tags: TAG_LABELS
            .iter()
            .filter(|(code, _)| tag_codes.contains(code))
            .map(|(_, label)| label.to_string())
            .collect(),
        collins: fields[6].parse().unwrap_or(0),
        oxford3000: fields[7] == "1",
        rank: fields[8].parse().unwrap_or(0),
        forms: parse_exchange(fields[5]),
        extras: None,
    })
}

fn parse_extras(line: &str) -> Option<ExtrasJson> {
    let fields: Vec<&str> = line.split('\t').collect();
    if fields.len() < 11 {
        return None;
    }
    let variant_raw = fields[3];
    let mut variant_type = String::new();
    let mut variant_word = String::new();
    if let Some(colon) = variant_raw.find(':') {
        if colon > 0 && colon < variant_raw.len() - 1 {
            variant_type = variant_raw[..colon].to_string();
            variant_word = variant_raw[colon + 1..].to_string();
        }
    }
    let mut confusables = Vec::new();
    for item in split_pipe(fields[4]) {
        if let Some(sep) = item.find(':') {
            if sep > 0 {
                confusables.push(ConfusableJson {
                    word: item[..sep].to_string(),
                    hint: item[sep + 1..].to_string(),
                    zh: String::new(),
                });
                continue;
            }
        }
        confusables.push(ConfusableJson {
            word: item,
            hint: String::new(),
            zh: String::new(),
        });
    }
    let mut examples = Vec::new();
    let ex_raw = fields[9];
    if !ex_raw.is_empty() {
        for part in ex_raw.split("|||") {
            if let Some(sep) = part.find("||") {
                if sep > 0 && sep + 2 < part.len() {
                    examples.push(ExampleJson {
                        en: part[..sep].to_string(),
                        zh: part[sep + 2..].to_string(),
                    });
                }
            }
        }
    }
    let mut phrasal_meaning = String::new();
    let mut phrasal_example = String::new();
    let phr_raw = fields[10];
    if !phr_raw.is_empty() {
        if let Some(sep) = phr_raw.find("||") {
            phrasal_meaning = phr_raw[..sep].to_string();
            phrasal_example = phr_raw[sep + 2..].to_string();
        } else {
            phrasal_meaning = phr_raw.to_string();
        }
    }
    Some(ExtrasJson {
        countability: fields[1].to_string(),
        cefr: fields[2].to_string(),
        variant_type,
        variant_word,
        confusables,
        collocations: split_pipe(fields[5]),
        synonyms: split_pipe(fields[6]),
        antonyms: split_pipe(fields[7]),
        family: split_pipe(fields[8]),
        examples,
        phrasal_meaning,
        phrasal_example,
    })
}

fn entry_of(dict: &DictIndexes, key: &str) -> Option<EntryJson> {
    let index = dict.entries.find(key.as_bytes())?;
    parse_entry(&dict.entries.line_at(index))
}

fn form_of(dict: &DictIndexes, key: &str) -> Option<(String, String)> {
    let index = dict.forms.find(key.as_bytes())?;
    let line = dict.forms.line_at(index);
    let fields: Vec<&str> = line.split('\t').collect();
    if fields.len() < 3 {
        return None;
    }
    Some((fields[1].to_string(), fields[2].to_string()))
}

fn brief_chinese(senses: &[SenseJson]) -> String {
    for sense in senses {
        let raw = sense.meaning.trim();
        if raw.is_empty() {
            continue;
        }
        let parts: Vec<&str> = raw
            .split(|c: char| matches!(c, ',' | '，' | ';' | '；'))
            .map(|p| p.trim())
            .filter(|p| !p.is_empty())
            .take(2)
            .collect();
        if !parts.is_empty() {
            return parts.join("、");
        }
    }
    String::new()
}

fn confusable_zh(dict: &DictIndexes, word: &str) -> String {
    let key = word.trim().to_lowercase();
    if key.is_empty() {
        return String::new();
    }
    let mut entry = entry_of(dict, &key);
    if entry.is_none() {
        if let Some((lemma, _)) = form_of(dict, &key) {
            entry = entry_of(dict, &lemma);
        }
    }
    match entry {
        Some(e) if !e.senses.is_empty() => brief_chinese(&e.senses),
        _ => String::new(),
    }
}

fn extras_of(dict: &DictIndexes, key: &str) -> Option<ExtrasJson> {
    let index = dict.extras.as_ref()?.find(key.as_bytes())?;
    let mut parsed = parse_extras(&dict.extras.as_ref().unwrap().line_at(index))?;
    if !parsed.confusables.is_empty() {
        for c in &mut parsed.confusables {
            if c.zh.is_empty() {
                c.zh = confusable_zh(dict, &c.word.clone());
            }
        }
    }
    Some(parsed)
}

fn entry_with_extras(dict: &DictIndexes, key: &str) -> Option<EntryJson> {
    let mut entry = entry_of(dict, key)?;
    let extras = extras_of(dict, key);
    entry.extras = match extras {
        Some(e) if !e.is_empty() => Some(e),
        _ => None,
    };
    Some(entry)
}

fn phrasal_lemma_of(dict: &DictIndexes, key: &str) -> Option<String> {
    let index = dict.phrasal_forms.as_ref()?.find(key.as_bytes())?;
    let line = dict.phrasal_forms.as_ref().unwrap().line_at(index);
    let fields: Vec<&str> = line.split('\t').collect();
    if fields.len() < 2 || fields[1].is_empty() {
        return None;
    }
    Some(fields[1].to_string())
}

fn synthetic_phrasal_entry(lemma: &str, extras: &Option<ExtrasJson>) -> Option<EntryJson> {
    let extras = extras.as_ref()?;
    if extras.phrasal_meaning.is_empty() {
        return None;
    }
    Some(EntryJson {
        word: lemma.to_string(),
        phonetic: String::new(),
        senses: vec![SenseJson {
            pos: "phr. v.".to_string(),
            meaning: extras.phrasal_meaning.clone(),
        }],
        tags: vec![],
        collins: 0,
        oxford3000: false,
        rank: 0,
        forms: HashMap::new(),
        extras: Some(extras.clone()),
    })
}

fn lookup(dict: &DictIndexes, text: &str) -> Option<LookupJson> {
    let query = collapse(text);
    let key = strip_edges(&query).to_lowercase();
    if key.is_empty() || !looks_like_english_term(&key) {
        return None;
    }
    if let Some(entry) = entry_with_extras(dict, &key) {
        return Some(LookupJson {
            query,
            inflection_note: None,
            entry,
        });
    }
    if let Some((lemma, form_type)) = form_of(dict, &key) {
        if let Some(entry) = entry_with_extras(dict, &lemma) {
            let label = FORM_LABELS
                .iter()
                .find(|(code, _)| *code == form_type)
                .map(|(_, label)| *label)
                .unwrap_or("变形");
            return Some(LookupJson {
                query,
                inflection_note: Some(format!("{key} 是 {lemma} 的{label}")),
                entry,
            });
        }
    }
    if key.len() > 2 && key.ends_with("'s") {
        let base = &key[..key.len() - 2];
        if let Some(entry) = entry_with_extras(dict, base) {
            return Some(LookupJson {
                query,
                inflection_note: None,
                entry,
            });
        }
    }
    let key_extras = extras_of(dict, &key);
    if let Some(extras) = &key_extras {
        if !extras.variant_word.is_empty() {
            if let Some(entry) = entry_with_extras(dict, &extras.variant_word.clone()) {
                let label = if extras.variant_type == "US" {
                    "英式拼写"
                } else {
                    "美式拼写"
                };
                return Some(LookupJson {
                    query,
                    inflection_note: Some(format!(
                        "{key} 为 {} 的{label}",
                        extras.variant_word
                    )),
                    entry,
                });
            }
        }
    }
    if let Some(phrasal_lemma) = phrasal_lemma_of(dict, &key) {
        if let Some(entry) = entry_with_extras(dict, &phrasal_lemma) {
            return Some(LookupJson {
                query,
                inflection_note: Some(format!("{key} 是 {phrasal_lemma} 的变形")),
                entry,
            });
        }
        let lemma_extras = extras_of(dict, &phrasal_lemma);
        if let Some(synthetic) = synthetic_phrasal_entry(&phrasal_lemma, &lemma_extras) {
            return Some(LookupJson {
                query,
                inflection_note: Some(format!("{key} 是 {phrasal_lemma} 的变形")),
                entry: synthetic,
            });
        }
    }
    if let Some(synthetic) = synthetic_phrasal_entry(&key, &key_extras) {
        return Some(LookupJson {
            query,
            inflection_note: None,
            entry: synthetic,
        });
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    fn fixture() -> DictIndexes {
        DictIndexes {
            entries: LineIndex::new(
                "abandon\tabandon\təˈbændən\tvt. 放弃, 抛弃\\nvi. 放弃\tnoun 形容词\ta:b\t2\t1\t100\nhello\thello\thəˈləʊ\tint. 你好\t\t\t0\t0\t50\nlook up\tlook up\t\tvi. 查找\t\t\t0\t0\t10\n"
                    .as_bytes()
                    .to_vec(),
            ),
            forms: LineIndex::new("abandoned\tabandon\tp\nwent\tgo\tp\n".as_bytes().to_vec()),
            extras: Some(LineIndex::new(
                "abandon\tU\tB2\t\tadapt:改编\tcoll1|coll2\tsyn1\tant1\tfam1\ten one||译文一|||en two||译文二\tphr meaning||phr example\nlook up\t\t\t\t\t\t\t\t\t\tlookup meaning||lookup example\n"
                    .as_bytes()
                    .to_vec(),
            )),
            phrasal_forms: Some(LineIndex::new(
                "looking up\tlook up\n".as_bytes().to_vec(),
            )),
        }
    }

    #[test]
    fn direct_entry_parses_senses_tags_and_extras() {
        let dict = fixture();
        let l = lookup(&dict, "abandon").expect("direct");
        assert_eq!(l.entry.word, "abandon");
        assert_eq!(l.entry.senses.len(), 2);
        assert_eq!(l.entry.senses[0].pos, "vt.");
        assert_eq!(l.entry.senses[0].meaning, "放弃, 抛弃");
        assert_eq!(l.entry.collins, 2);
        assert!(l.entry.oxford3000);
        let extras = l.entry.extras.expect("extras");
        assert_eq!(extras.countability, "U");
        assert_eq!(extras.cefr, "B2");
        assert_eq!(extras.examples.len(), 2);
        assert_eq!(extras.examples[1].zh, "译文二");
        assert_eq!(extras.phrasal_meaning, "phr meaning");
        assert_eq!(extras.confusables[0].word, "adapt");
    }

    #[test]
    fn form_lookup_reports_lemma() {
        let dict = fixture();
        let l = lookup(&dict, "abandoned").expect("form");
        assert_eq!(l.entry.word, "abandon");
        assert_eq!(l.inflection_note.as_deref(), Some("abandoned 是 abandon 的过去式"));
    }

    #[test]
    fn synthetic_phrasal_entry_from_extras() {
        let dict = fixture();
        let l = lookup(&dict, "looking up").expect("phrasal lemma");
        assert_eq!(l.inflection_note.as_deref(), Some("looking up 是 look up 的变形"));
    }

    #[test]
    fn ux_variant_and_miss() {
        let dict = fixture();
        assert!(lookup(&dict, "hello").is_some());
        assert!(lookup(&dict, "zzqqx").is_none());
        assert!(lookup(&dict, "12345").is_none());
    }
}
