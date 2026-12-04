use anyhow::Result;
use chrono::Utc;
use rusqlite::{params, Row};

use crate::db;
use crate::domain::models::{ReviewRating, ReviewResult, VocabStats, VocabWord};
use crate::domain::srs::calculate_next_review;

fn map_vocab_row(row: &Row<'_>) -> rusqlite::Result<VocabWord> {
    Ok(VocabWord {
        id: row.get(0)?,
        word: row.get(1)?,
        phonetic: row.get(2)?,
        part_of_speech: row.get(3)?,
        meaning_zh: row.get(4)?,
        example_en: row.get(5)?,
        example_zh: row.get(6)?,
        familiarity: row.get(7)?,
        ease_factor: row.get(8)?,
        interval_days: row.get(9)?,
        repetitions: row.get(10)?,
        lapse_count: row.get(11)?,
        next_review_at: row.get(12)?,
        last_reviewed_at: row.get(13)?,
    })
}

pub fn get_today_vocab_queue(limit: u32) -> Result<Vec<VocabWord>> {
    let now = Utc::now().to_rfc3339();
    db::with_conn(|conn| {
        let mut stmt = conn.prepare(
            "SELECT id, word, phonetic, part_of_speech, meaning_zh, example_en, example_zh,
                    familiarity, ease_factor, interval_days, repetitions, lapse_count,
                    next_review_at, last_reviewed_at
             FROM vocab_words
             WHERE next_review_at <= ?1
             ORDER BY familiarity ASC, next_review_at ASC, id ASC
             LIMIT ?2",
        )?;
        let rows = stmt.query_map(params![now, limit as i64], map_vocab_row)?;
        let mut out = Vec::new();
        for row in rows {
            out.push(row?);
        }
        Ok(out)
    })
}

pub fn submit_vocab_review(word_id: i64, rating: ReviewRating) -> Result<ReviewResult> {
    let now = Utc::now();
    let now_str = now.to_rfc3339();

    db::with_conn(|conn| {
        let word: VocabWord = conn.query_row(
            "SELECT id, word, phonetic, part_of_speech, meaning_zh, example_en, example_zh,
                    familiarity, ease_factor, interval_days, repetitions, lapse_count,
                    next_review_at, last_reviewed_at
             FROM vocab_words
             WHERE id = ?1",
            params![word_id],
            map_vocab_row,
        )?;

        let update = calculate_next_review(&word, rating, now);
        let next_review_str = update.next_review_at.to_rfc3339();

        conn.execute(
            "UPDATE vocab_words
             SET familiarity = ?1,
                 ease_factor = ?2,
                 interval_days = ?3,
                 repetitions = ?4,
                 lapse_count = ?5,
                 next_review_at = ?6,
                 last_reviewed_at = ?7
             WHERE id = ?8",
            params![
                update.familiarity,
                update.ease_factor,
                update.interval_days,
                update.repetitions,
                update.lapse_count,
                next_review_str,
                now_str,
                word_id
            ],
        )?;

        let rating_str = match rating {
            ReviewRating::Known => "known",
            ReviewRating::Fuzzy => "fuzzy",
            ReviewRating::Forgot => "forgot",
        };
        conn.execute(
            "INSERT INTO vocab_review_logs (word_id, rating, reviewed_at)
             VALUES (?1, ?2, ?3)",
            params![word_id, rating_str, now_str],
        )?;

        let updated_word = VocabWord {
            familiarity: update.familiarity,
            ease_factor: update.ease_factor,
            interval_days: update.interval_days,
            repetitions: update.repetitions,
            lapse_count: update.lapse_count,
            next_review_at: next_review_str,
            last_reviewed_at: Some(now_str),
            ..word
        };

        Ok(ReviewResult {
            word: updated_word,
            requeue_in_session: update.requeue_in_session,
        })
    })
}

pub fn add_vocab_word(
    word: String,
    phonetic: String,
    part_of_speech: String,
    meaning_zh: String,
    example_en: String,
    example_zh: String,
) -> Result<VocabWord> {
    let now = Utc::now().to_rfc3339();
    db::with_conn(|conn| {
        conn.execute(
            "INSERT INTO vocab_words (
                word, phonetic, part_of_speech, meaning_zh, example_en, example_zh, next_review_at
             ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
            params![
                word,
                phonetic,
                part_of_speech,
                meaning_zh,
                example_en,
                example_zh,
                now
            ],
        )?;
        let id = conn.last_insert_rowid();
        Ok(VocabWord {
            id,
            word,
            phonetic,
            part_of_speech,
            meaning_zh,
            example_en,
            example_zh,
            familiarity: 0,
            ease_factor: 2.5,
            interval_days: 0.0,
            repetitions: 0,
            lapse_count: 0,
            next_review_at: now,
            last_reviewed_at: None,
        })
    })
}

pub fn list_vocab_words(query: Option<String>) -> Result<Vec<VocabWord>> {
    db::with_conn(|conn| {
        let mut out = Vec::new();
        if let Some(q) = query.filter(|s| !s.trim().is_empty()) {
            let pattern = format!("%{}%", q.trim());
            let mut stmt = conn.prepare(
                "SELECT id, word, phonetic, part_of_speech, meaning_zh, example_en, example_zh,
                        familiarity, ease_factor, interval_days, repetitions, lapse_count,
                        next_review_at, last_reviewed_at
                 FROM vocab_words
                 WHERE word LIKE ?1 OR meaning_zh LIKE ?1
                 ORDER BY id DESC",
            )?;
            let rows = stmt.query_map(params![pattern], map_vocab_row)?;
            for row in rows {
                out.push(row?);
            }
        } else {
            let mut stmt = conn.prepare(
                "SELECT id, word, phonetic, part_of_speech, meaning_zh, example_en, example_zh,
                        familiarity, ease_factor, interval_days, repetitions, lapse_count,
                        next_review_at, last_reviewed_at
                 FROM vocab_words
                 ORDER BY id DESC",
            )?;
            let rows = stmt.query_map([], map_vocab_row)?;
            for row in rows {
                out.push(row?);
            }
        }
        Ok(out)
    })
}

pub fn get_vocab_stats() -> Result<VocabStats> {
    let now = Utc::now().to_rfc3339();
    let today_prefix = Utc::now().format("%Y-%m-%d").to_string();
    let today_pattern = format!("{today_prefix}%");

    db::with_conn(|conn| {
        let total_words: i64 =
            conn.query_row("SELECT COUNT(*) FROM vocab_words", [], |r| r.get(0))?;
        let due_today: i64 = conn.query_row(
            "SELECT COUNT(*) FROM vocab_words WHERE next_review_at <= ?1",
            params![now],
            |r| r.get(0),
        )?;
        let mastered_words: i64 = conn.query_row(
            "SELECT COUNT(*) FROM vocab_words WHERE familiarity >= 4",
            [],
            |r| r.get(0),
        )?;
        let reviewed_today: i64 = conn.query_row(
            "SELECT COUNT(DISTINCT word_id) FROM vocab_review_logs WHERE reviewed_at LIKE ?1",
            params![today_pattern],
            |r| r.get(0),
        )?;

        Ok(VocabStats {
            total_words,
            due_today,
            mastered_words,
            reviewed_today,
        })
    })
}
