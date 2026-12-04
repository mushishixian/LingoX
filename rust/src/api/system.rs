use anyhow::Result;

use crate::api::vocab::get_vocab_stats;
use crate::db;
use crate::domain::models::DashboardSummary;

pub fn init_database(db_path: String) -> Result<()> {
    db::init_db(&db_path)
}

pub fn health_check() -> String {
    "lingox_core:ok".to_string()
}

pub fn get_dashboard_summary() -> Result<DashboardSummary> {
    let vocab_stats = get_vocab_stats()?;
    let (chat_session_count, translation_count) = db::with_conn(|conn| {
        let chats: i64 =
            conn.query_row("SELECT COUNT(*) FROM chat_sessions", [], |r| r.get(0))?;
        let translations: i64 =
            conn.query_row("SELECT COUNT(*) FROM translation_records", [], |r| r.get(0))?;
        Ok((chats, translations))
    })?;

    Ok(DashboardSummary {
        chat_session_count,
        translation_count,
        vocab_stats,
    })
}
