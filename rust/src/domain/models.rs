use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct ChatSession {
    pub id: i64,
    pub title: String,
    pub scenario: String,
    pub created_at: String,
    pub updated_at: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct ChatMessage {
    pub id: i64,
    pub session_id: i64,
    pub role: String,
    pub content: String,
    pub feedback: Option<String>,
    pub created_at: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct TranslationRecord {
    pub id: i64,
    pub direction: String,
    pub source_text: String,
    pub user_translation: String,
    pub reference_translation: String,
    pub corrected_text: String,
    pub feedback: String,
    pub issues_json: String,
    pub is_favorite: bool,
    pub created_at: String,
}

#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq)]
pub enum ReviewRating {
    Known,
    Fuzzy,
    Forgot,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct VocabWord {
    pub id: i64,
    pub word: String,
    pub phonetic: String,
    pub part_of_speech: String,
    pub meaning_zh: String,
    pub example_en: String,
    pub example_zh: String,
    pub familiarity: i32,
    pub ease_factor: f64,
    pub interval_days: f64,
    pub repetitions: i32,
    pub lapse_count: i32,
    pub next_review_at: String,
    pub last_reviewed_at: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct ReviewResult {
    pub word: VocabWord,
    pub requeue_in_session: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct VocabStats {
    pub total_words: i64,
    pub due_today: i64,
    pub mastered_words: i64,
    pub reviewed_today: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct AppSettings {
    pub theme_mode: String,
    pub theme_color: String,
    pub daily_new_words: i32,
    pub daily_review_limit: i32,
    pub auto_play_audio: bool,
    pub ai_base_url: String,
    pub ai_api_key: String,
    pub ai_model: String,
}

impl Default for AppSettings {
    fn default() -> Self {
        Self {
            theme_mode: "system".to_string(),
            theme_color: "zinc".to_string(),
            daily_new_words: 20,
            daily_review_limit: 80,
            auto_play_audio: true,
            ai_base_url: "https://api.openai.com/v1".to_string(),
            ai_api_key: String::new(),
            ai_model: "gpt-4o-mini".to_string(),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct DashboardSummary {
    pub chat_session_count: i64,
    pub translation_count: i64,
    pub vocab_stats: VocabStats,
}
