use anyhow::Result;
use chrono::Utc;
use rusqlite::params;

use crate::db;
use crate::domain::models::{ChatMessage, ChatSession};

pub fn create_chat_session(title: String, scenario: String) -> Result<ChatSession> {
    let now = Utc::now().to_rfc3339();
    db::with_conn(|conn| {
        conn.execute(
            "INSERT INTO chat_sessions (title, scenario, created_at, updated_at)
             VALUES (?1, ?2, ?3, ?4)",
            params![title, scenario, now, now],
        )?;
        let id = conn.last_insert_rowid();
        Ok(ChatSession {
            id,
            title,
            scenario,
            created_at: now.clone(),
            updated_at: now,
        })
    })
}

pub fn list_chat_sessions() -> Result<Vec<ChatSession>> {
    db::with_conn(|conn| {
        let mut stmt = conn.prepare(
            "SELECT id, title, scenario, created_at, updated_at
             FROM chat_sessions
             ORDER BY updated_at DESC, id DESC",
        )?;
        let rows = stmt.query_map([], |row| {
            Ok(ChatSession {
                id: row.get(0)?,
                title: row.get(1)?,
                scenario: row.get(2)?,
                created_at: row.get(3)?,
                updated_at: row.get(4)?,
            })
        })?;
        let mut out = Vec::new();
        for row in rows {
            out.push(row?);
        }
        Ok(out)
    })
}

pub fn delete_chat_session(session_id: i64) -> Result<()> {
    db::with_conn(|conn| {
        conn.execute("DELETE FROM chat_sessions WHERE id = ?1", params![session_id])?;
        Ok(())
    })
}

pub fn get_chat_messages(session_id: i64) -> Result<Vec<ChatMessage>> {
    db::with_conn(|conn| {
        let mut stmt = conn.prepare(
            "SELECT id, session_id, role, content, feedback, created_at
             FROM chat_messages
             WHERE session_id = ?1
             ORDER BY id ASC",
        )?;
        let rows = stmt.query_map(params![session_id], |row| {
            Ok(ChatMessage {
                id: row.get(0)?,
                session_id: row.get(1)?,
                role: row.get(2)?,
                content: row.get(3)?,
                feedback: row.get(4)?,
                created_at: row.get(5)?,
            })
        })?;
        let mut out = Vec::new();
        for row in rows {
            out.push(row?);
        }
        Ok(out)
    })
}

pub fn add_chat_message(
    session_id: i64,
    role: String,
    content: String,
    feedback: Option<String>,
) -> Result<ChatMessage> {
    let now = Utc::now().to_rfc3339();
    db::with_conn(|conn| {
        conn.execute(
            "INSERT INTO chat_messages (session_id, role, content, feedback, created_at)
             VALUES (?1, ?2, ?3, ?4, ?5)",
            params![session_id, role, content, feedback, now],
        )?;
        let id = conn.last_insert_rowid();
        conn.execute(
            "UPDATE chat_sessions SET updated_at = ?1 WHERE id = ?2",
            params![now, session_id],
        )?;
        Ok(ChatMessage {
            id,
            session_id,
            role,
            content,
            feedback,
            created_at: now,
        })
    })
}
