use anyhow::Result;
use chrono::Utc;
use rusqlite::{params, Connection};

use crate::domain::models::AppSettings;

struct SeedWord {
    word: &'static str,
    phonetic: &'static str,
    pos: &'static str,
    meaning_zh: &'static str,
    example_en: &'static str,
    example_zh: &'static str,
}

const SEED_WORDS: &[SeedWord] = &[
    SeedWord {
        word: "articulate",
        phonetic: "/ɑːrˈtɪkjuleɪt/",
        pos: "v. / adj.",
        meaning_zh: "清晰地表达；善于表达的",
        example_en: "She was able to articulate her ideas clearly during the meeting.",
        example_zh: "她在会议期间能够清晰地表达自己的想法。",
    },
    SeedWord {
        word: "resilient",
        phonetic: "/rɪˈzɪliənt/",
        pos: "adj.",
        meaning_zh: "有韧性的；能迅速恢复的",
        example_en: "Building a resilient learning habit takes patience and consistency.",
        example_zh: "养成有韧性的学习习惯需要耐心和坚持。",
    },
    SeedWord {
        word: "nuance",
        phonetic: "/ˈnjuːɑːns/",
        pos: "n.",
        meaning_zh: "细微差别；微妙之处",
        example_en: "Understanding cultural nuances helps you sound much more natural.",
        example_zh: "理解文化上的细微差别能让你说话更地道。",
    },
    SeedWord {
        word: "pragmatic",
        phonetic: "/præɡˈmætɪk/",
        pos: "adj.",
        meaning_zh: "务实的；实用主义的",
        example_en: "Let's take a pragmatic approach to solving this performance issue.",
        example_zh: "让我们用务实的方法来解决这个性能问题。",
    },
    SeedWord {
        word: "coherent",
        phonetic: "/koʊˈhɪrənt/",
        pos: "adj.",
        meaning_zh: "连贯的；条理清晰的",
        example_en: "Your essay needs a more coherent structure between paragraphs.",
        example_zh: "你的文章段落之间需要更连贯的结构。",
    },
    SeedWord {
        word: "elaborate",
        phonetic: "/ɪˈlæbəreɪt/",
        pos: "v. / adj.",
        meaning_zh: "详细阐述；精心制作的",
        example_en: "Could you elaborate on how your team handled that deadline?",
        example_zh: "你能详细说明你们团队当时是如何应对那个截止日期的吗？",
    },
    SeedWord {
        word: "streamline",
        phonetic: "/ˈstriːmlaɪn/",
        pos: "v.",
        meaning_zh: "精简；使高效运转",
        example_en: "We redesigned the workflow to streamline daily reviews.",
        example_zh: "我们重新设计了工作流，以精简日常复习流程。",
    },
    SeedWord {
        word: "inevitable",
        phonetic: "/ɪnˈevɪtəbl/",
        pos: "adj.",
        meaning_zh: "不可避免的；必然发生的",
        example_en: "Making mistakes is an inevitable part of mastering a language.",
        example_zh: "犯错是掌握一门语言过程中不可避免的一部分。",
    },
    SeedWord {
        word: "context",
        phonetic: "/ˈkɑːntekst/",
        pos: "n.",
        meaning_zh: "语境；上下文；背景",
        example_en: "Memorizing words in context is far more effective than rote lists.",
        example_zh: "在语境中记忆单词远比死记硬背单词表更有效。",
    },
    SeedWord {
        word: "persevere",
        phonetic: "/ˌpɜːrsəˈvɪr/",
        pos: "v.",
        meaning_zh: "坚持不懈；锲而不舍",
        example_en: "If you persevere for ten minutes a day, your fluency will grow.",
        example_zh: "如果你每天坚持十分钟，你的流利度就会稳步提升。",
    },
    SeedWord {
        word: "insightful",
        phonetic: "/ˈɪnsaɪtfl/",
        pos: "adj.",
        meaning_zh: "有深刻见解的；富有洞察力的",
        example_en: "The mentor gave insightful feedback on my pronunciation.",
        example_zh: "导师对我的发音给出了非常有见地的反馈。",
    },
    SeedWord {
        word: "momentum",
        phonetic: "/moʊˈmentəm/",
        pos: "n.",
        meaning_zh: "势头；动力",
        example_en: "Short daily sessions help you keep your learning momentum alive.",
        example_zh: "每天简短的练习能帮你保持学习的势头。",
    },
];

/// Runs schema creation, pragmas, and initial seed data insertion.
pub fn run_migrations(conn: &Connection) -> Result<()> {
    conn.execute_batch(
        "
        PRAGMA journal_mode = WAL;
        PRAGMA foreign_keys = ON;

        CREATE TABLE IF NOT EXISTS schema_migrations (
            version INTEGER PRIMARY KEY,
            applied_at TEXT NOT NULL
        );

        CREATE TABLE IF NOT EXISTS chat_sessions (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            title TEXT NOT NULL,
            scenario TEXT NOT NULL,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL
        );

        CREATE TABLE IF NOT EXISTS chat_messages (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            session_id INTEGER NOT NULL,
            role TEXT NOT NULL,
            content TEXT NOT NULL,
            feedback TEXT,
            created_at TEXT NOT NULL,
            FOREIGN KEY (session_id) REFERENCES chat_sessions(id) ON DELETE CASCADE
        );

        CREATE TABLE IF NOT EXISTS translation_records (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            direction TEXT NOT NULL,
            source_text TEXT NOT NULL,
            user_translation TEXT NOT NULL,
            reference_translation TEXT NOT NULL,
            corrected_text TEXT NOT NULL DEFAULT '',
            feedback TEXT NOT NULL,
            issues_json TEXT NOT NULL DEFAULT '[]',
            is_favorite INTEGER NOT NULL DEFAULT 0,
            created_at TEXT NOT NULL
        );

        CREATE TABLE IF NOT EXISTS vocab_words (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            word TEXT NOT NULL UNIQUE,
            phonetic TEXT NOT NULL,
            part_of_speech TEXT NOT NULL,
            meaning_zh TEXT NOT NULL,
            example_en TEXT NOT NULL,
            example_zh TEXT NOT NULL,
            familiarity INTEGER NOT NULL DEFAULT 0,
            ease_factor REAL NOT NULL DEFAULT 2.5,
            interval_days REAL NOT NULL DEFAULT 0.0,
            repetitions INTEGER NOT NULL DEFAULT 0,
            lapse_count INTEGER NOT NULL DEFAULT 0,
            next_review_at TEXT NOT NULL,
            last_reviewed_at TEXT
        );

        CREATE TABLE IF NOT EXISTS vocab_review_logs (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            word_id INTEGER NOT NULL,
            rating TEXT NOT NULL,
            reviewed_at TEXT NOT NULL,
            FOREIGN KEY (word_id) REFERENCES vocab_words(id) ON DELETE CASCADE
        );

        CREATE TABLE IF NOT EXISTS app_settings (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
        );

        CREATE TABLE IF NOT EXISTS study_cards (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            source TEXT NOT NULL,
            source_label TEXT NOT NULL,
            category TEXT NOT NULL,
            front TEXT NOT NULL,
            back TEXT NOT NULL,
            typing_answer TEXT,
            original_text TEXT NOT NULL DEFAULT '',
            suggestion_text TEXT NOT NULL DEFAULT '',
            tags_json TEXT NOT NULL DEFAULT '[]',
            anki_note_id INTEGER,
            anki_sync_status TEXT NOT NULL DEFAULT 'pending',
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL
        );
        ",
    )?;

    let now = Utc::now().to_rfc3339();
    conn.execute(
        "INSERT OR IGNORE INTO schema_migrations (version, applied_at) VALUES (1, ?1)",
        params![now],
    )?;

    seed_vocab_if_empty(conn, &now)?;
    seed_settings_if_empty(conn)?;

    Ok(())
}

fn seed_vocab_if_empty(conn: &Connection, now: &str) -> Result<()> {
    let count: i64 = conn.query_row("SELECT COUNT(*) FROM vocab_words", [], |r| r.get(0))?;
    if count > 0 {
        return Ok(());
    }

    let mut stmt = conn.prepare(
        "INSERT INTO vocab_words (
            word, phonetic, part_of_speech, meaning_zh, example_en, example_zh, next_review_at
        ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
    )?;
    for item in SEED_WORDS {
        stmt.execute(params![
            item.word,
            item.phonetic,
            item.pos,
            item.meaning_zh,
            item.example_en,
            item.example_zh,
            now
        ])?;
    }
    Ok(())
}

fn seed_settings_if_empty(conn: &Connection) -> Result<()> {
    let defaults = AppSettings::default();
    let pairs = [
        ("theme_mode", defaults.theme_mode),
        ("theme_color", defaults.theme_color),
        ("daily_new_words", defaults.daily_new_words.to_string()),
        ("daily_review_limit", defaults.daily_review_limit.to_string()),
        ("auto_play_audio", defaults.auto_play_audio.to_string()),
        ("ai_base_url", defaults.ai_base_url),
        ("ai_api_key", defaults.ai_api_key),
        ("ai_model", defaults.ai_model),
    ];

    let mut stmt =
        conn.prepare("INSERT OR IGNORE INTO app_settings (key, value) VALUES (?1, ?2)")?;
    for (k, v) in pairs {
        stmt.execute(params![k, v])?;
    }
    Ok(())
}
