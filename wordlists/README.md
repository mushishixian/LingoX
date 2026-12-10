# 英语学习词表资源库 (`wordlists/`)

本目录整理了从开源项目下载的英语易混淆词、短语动词、牛津分级短语与固定搭配、语法/拼写避坑词表（独立存放于项目根目录 `wordlists/`，不打入 Flutter 应用资源包）。

---

## 1. 易混淆词 (`01_confusing_words/`)

来源：[languagetool-org/languagetool (`en` resource)](https://github.com/languagetool-org/languagetool/tree/master/languagetool-language-modules/en/src/main/resources/org/languagetool/resource/en)

| 文件 | 大小 | 行数 | 说明 |
|---|---:|---:|---|
| `confusion_sets.txt` | 94K | 871 | 核心易混淆词对（以同音词、形近词为主，格式 `word1; word2; factor`） |
| `word_definitions.txt` | 33K | 1,510 | 配套超精简英文释义（`< 40` 字符，与 `confusion_sets.txt` 配合使用） |
| `confusion_sets_extended.txt` | 792K | 11,848 | 扩展版易混淆词对集合（词量更大，适合进阶检索） |
| `lexkite_confused_words.csv` | 82 行 | 学习者常混词组（affect/effect、say/tell 等），来源 Lexkite Editorial Team 开源数据集（CC BY 4.0，见 `tools/build_lexkite_confusables.py`） |
| `homophones_sts10_pairs.txt` | 8,339 行 | 同音词对（Wiktionary 派生列表，来源 sts10/homophones） |
| `homophones_pimentel.csv` | 641 行 | 同音词组精选列表（来源 pimentel/homophones） |

---

## 2. 短语动词 (`02_phrasal_verbs/`)

来源：
- [danilobatistaqueiroz/common-english-phrasal-verbs](https://github.com/danilobatistaqueiroz/common-english-phrasal-verbs)
- [WithEnglishWeCan/generated-english-phrasal-verbs](https://github.com/WithEnglishWeCan/generated-english-phrasal-verbs)

| 文件 | 大小 | 行数 | 说明 |
|---|---:|---:|---|
| `778-common-phrasal.csv` | 76K | 778 | 精简版 778 个高频短语动词 |
| `common-phrasals-verbs.csv` | 1.3M | 7,555 | 完整版常用短语动词（含多义项与例句） |
| `phrasal.verbs.build.json` | 2.1M | 33,567 | 结构化 JSON 短语动词词库 |

---

## 3. 牛津分级短语与固定搭配 (`03_oxford_phrases_and_collocations/`)

来源：
- [nalgeon/words](https://github.com/nalgeon/words/tree/main/data)
- [ciwga/Oxford3000_Vocab](https://github.com/ciwga/Oxford3000_Vocab)

| 文件 | 大小 | 行数 | 说明 |
|---|---:|---:|---|
| `oxford-phrase.csv` | 152K | 751 | Oxford Phrase List（按 A1–C1 分级的核心短语，最推荐入门先刷） |
| `oxford-opal.csv` | 400K | 2,097 | Oxford Phrasal Academic Lexicon（学术常用短语与表达） |
| `oxford-5k.csv` | 1.1M | 5,949 | Oxford 5000 核心分级词汇 |
| `oxford3000_vocabulary_with_collocations_and_definitions_datasets.csv` | 685K | 3,355 | Oxford 3000 词汇 + 释义 + 例句 + 常见固定搭配（Collocations） |

---

## 4. 语法与拼写避坑词表 (`04_grammar_and_spelling_pitfalls/`)

来源：[languagetool-org/languagetool (`en` resource)](https://github.com/languagetool-org/languagetool/tree/master/languagetool-language-modules/en/src/main/resources/org/languagetool/resource/en)

| 文件 | 大小 | 行数 | 说明 |
|---|---:|---:|---|
| `uncountable.txt` | 63K | 5,640 | 纯不可数名词表 |
| `partlycountable.txt` | 28K | 2,938 | 部分可数/不可数名词表 |
| `compounds.txt` | 140K | 9,058 | 复合词连写与连字符规范表 |
| `en-US-GB.txt` | 114K | 4,803 | 美式 vs 英式拼写对照表 |
| `multiwords.txt` | 151K | 8,209 | 固定多词短语/词组表 |
| `specific_case.txt` | 85K | 5,620 | 固定大小写专有名词/缩写表 |
| `common_words.txt` | 77K | 9,979 | 英语高频基础词表 |

---

## 5. 词族 (`05_word_families/`)

来源：[colinfang/word-freq (`basewords_130`)](https://github.com/colinfang/word-freq/tree/main/word_freq/basewords_130)（BNC/COCA 前 10,000 词族）

| 文件 | 说明 |
|---|---|
| `basewrd1.txt` ~ `basewrd10.txt` | 按词频分段的 BNC/COCA 词族表（核心词 + 同源衍生词 + 词频） |

---

## 6. 中英双语例句 (`06_bilingual_examples/`)

来源：[Manythings.org / Tatoeba (`cmn-eng.zip`)](https://www.manythings.org/anki/)（CC-BY 2.0）

| 文件 | 大小 | 说明 |
|---|---|---|
| `cmn.txt` | 4.4M | 英语-中文双语平行例句（Tab 分隔：`en\tzh\tattribution`） |
| `tatoeba_cmn_eng.tsv` | - | Tatoeba eng-cmn 对（中文转简体），与 `cmn.txt` 的对合并而成（Tab 分隔：`en\tzh`） |

补充：`tatoeba_cmn_eng.tsv` 由 [Tatoeba](https://tatoeba.org/) 导出的数据（英语句子 + 中文句子及两两之间的链接）构建而成，中文已转简体，并与 `cmn.txt` 中的例句对合并。格式为 `en\tzh`。

- 来源（[Tatoeba exports](https://downloads.tatoeba.org/exports/per_language/)）：
  - https://downloads.tatoeba.org/exports/per_language/cmn/cmn_sentences.tsv.bz2
  - https://downloads.tatoeba.org/exports/per_language/eng/eng_sentences.tsv.bz2
  - https://downloads.tatoeba.org/exports/per_language/cmn/cmn-eng_links.tsv.bz2
- 许可证：CC BY 2.0 FR

如需重新生成：

```bash
<venv python> tools/fetch_tatoeba_pairs.py --src DIR
```

（`--src DIR` 指定包含上述三个源文件的目录；不带 `--src` 则自动下载到临时目录。需在 venv 中安装 `opencc-python-reimplemented`：`python3 -m venv .venv && .venv/bin/pip install opencc-python-reimplemented`。）

---

## 7. 语法练习 (`07_grammar/`)

| 文件 | 说明 | 来源 | 许可证 |
|---|---|---|---|
| `languagetool_en_grammar.xml` | LanguageTool 英语语法规则，含错误句与修正示例 | [languagetool-org/languagetool](https://github.com/languagetool-org/languagetool) | LGPL-2.1-or-later |
| `gec_targeted_corrections_esl.jsonl` | 针对英语学习者常见错误的语法纠错句对 | [martinsr/gec-targeted-corrections-esl](https://huggingface.co/datasets/martinsr/gec-targeted-corrections-esl) | MIT |
| `blimp/*.jsonl` | BLiMP 16 类语法对比句（合乎语法 / 不合乎语法） | [alexwarstadt/blimp](https://github.com/alexwarstadt/blimp) | CC BY 4.0 |
| `english_5k.jsonl` | 英语语法选择题（动词形式、冠词、介词） | [Abhilash-AI-Lab/english-5k](https://huggingface.co/datasets/Abhilash-AI-Lab/english-5k) | Apache-2.0 |
| `esl_grammar_error_patterns.csv` | ESL 常见语法错误模式、修正与规则说明 | [theluckystrike/esl-grammar-error-patterns](https://huggingface.co/datasets/theluckystrike/esl-grammar-error-patterns) | CC BY 4.0 |
