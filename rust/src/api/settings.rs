use anyhow::Result;
use rusqlite::params;
use std::collections::HashMap;

use crate::db;
use crate::domain::models::AppSettings;

pub fn get_settings() -> Result<AppSettings> {
    db::with_conn(|conn| {
        let mut stmt = conn.prepare("SELECT key, value FROM app_settings")?;
        let rows = stmt.query_map([], |row| {
            Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?))
        })?;
        let mut map = HashMap::new();
        for row in rows {
            let (k, v) = row?;
            map.insert(k, v);
        }

        let defaults = AppSettings::default();
        Ok(AppSettings {
            theme_mode: map
                .remove("theme_mode")
                .unwrap_or(defaults.theme_mode),
            theme_color: map
                .remove("theme_color")
                .unwrap_or(defaults.theme_color),
            daily_new_words: map
                .get("daily_new_words")
                .and_then(|v| v.parse().ok())
                .unwrap_or(defaults.daily_new_words),
            daily_review_limit: map
                .get("daily_review_limit")
                .and_then(|v| v.parse().ok())
                .unwrap_or(defaults.daily_review_limit),
            auto_play_audio: map
                .get("auto_play_audio")
                .and_then(|v| v.parse().ok())
                .unwrap_or(defaults.auto_play_audio),
            ai_base_url: map
                .remove("ai_base_url")
                .unwrap_or(defaults.ai_base_url),
            ai_api_key: map
                .remove("ai_api_key")
                .unwrap_or(defaults.ai_api_key),
            ai_model: map
                .remove("ai_model")
                .unwrap_or(defaults.ai_model),
        })
    })
}

pub fn update_settings(settings: AppSettings) -> Result<AppSettings> {
    let pairs = [
        ("theme_mode", settings.theme_mode.clone()),
        ("theme_color", settings.theme_color.clone()),
        ("daily_new_words", settings.daily_new_words.to_string()),
        (
            "daily_review_limit",
            settings.daily_review_limit.to_string(),
        ),
        ("auto_play_audio", settings.auto_play_audio.to_string()),
        ("ai_base_url", settings.ai_base_url.clone()),
        ("ai_api_key", settings.ai_api_key.clone()),
        ("ai_model", settings.ai_model.clone()),
    ];

    db::with_conn(|conn| {
        let mut stmt = conn.prepare(
            "INSERT INTO app_settings (key, value) VALUES (?1, ?2)
             ON CONFLICT(key) DO UPDATE SET value = excluded.value",
        )?;
        for (k, v) in pairs {
            stmt.execute(params![k, v])?;
        }
        Ok(settings)
    })
}
