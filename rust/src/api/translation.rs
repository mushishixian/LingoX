use anyhow::Result;
use chrono::Utc;
use rusqlite::params;

use crate::db;
use crate::domain::models::TranslationRecord;

pub fn save_translation_record(
    direction: String,
    source_text: String,
    user_translation: String,
    reference_translation: String,
    corrected_text: String,
    feedback: String,
    issues_json: String,
) -> Result<TranslationRecord> {
    let now = Utc::now().to_rfc3339();
    db::with_conn(|conn| {
        conn.execute(
            "INSERT INTO translation_records (
                direction, source_text, user_translation, reference_translation,
                corrected_text, feedback, issues_json, is_favorite, created_at
             ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, 0, ?8)",
            params![
                direction,
                source_text,
                user_translation,
                reference_translation,
                corrected_text,
                feedback,
                issues_json,
                now
            ],
        )?;
        let id = conn.last_insert_rowid();
        Ok(TranslationRecord {
            id,
            direction,
            source_text,
            user_translation,
            reference_translation,
            corrected_text,
            feedback,
            issues_json,
            is_favorite: false,
            created_at: now,
        })
    })
}

pub fn list_translation_records() -> Result<Vec<TranslationRecord>> {
    db::with_conn(|conn| {
        let mut stmt = conn.prepare(
            "SELECT id, direction, source_text, user_translation, reference_translation,
                    corrected_text, feedback, issues_json, is_favorite, created_at
             FROM translation_records
             ORDER BY id DESC",
        )?;
        let rows = stmt.query_map([], |row| {
            let fav_int: i64 = row.get(8)?;
            Ok(TranslationRecord {
                id: row.get(0)?,
                direction: row.get(1)?,
                source_text: row.get(2)?,
                user_translation: row.get(3)?,
                reference_translation: row.get(4)?,
                corrected_text: row.get(5)?,
                feedback: row.get(6)?,
                issues_json: row.get(7)?,
                is_favorite: fav_int != 0,
                created_at: row.get(9)?,
            })
        })?;
        let mut out = Vec::new();
        for row in rows {
            out.push(row?);
        }
        Ok(out)
    })
}

pub fn toggle_favorite_translation(id: i64) -> Result<bool> {
    db::with_conn(|conn| {
        let current: i64 = conn.query_row(
            "SELECT is_favorite FROM translation_records WHERE id = ?1",
            params![id],
            |r| r.get(0),
        )?;
        let next = if current == 0 { 1 } else { 0 };
        conn.execute(
            "UPDATE translation_records SET is_favorite = ?1 WHERE id = ?2",
            params![next, id],
        )?;
        Ok(next != 0)
    })
}

pub fn delete_translation_record(id: i64) -> Result<()> {
    db::with_conn(|conn| {
        conn.execute(
            "DELETE FROM translation_records WHERE id = ?1",
            params![id],
        )?;
        Ok(())
    })
}
