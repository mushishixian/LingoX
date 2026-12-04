use std::sync::Mutex;

use chrono::Utc;
use lingox_core::api::{chat, settings, system, translation, vocab};
use lingox_core::db;
use lingox_core::domain::models::{AppSettings, ReviewRating};
use lingox_core::domain::srs::calculate_next_review;

static TEST_MUTEX: Mutex<()> = Mutex::new(());

fn setup_in_memory() {
    db::init_in_memory().expect("in-memory DB init should succeed");
}

#[test]
fn test_health_and_seeded_vocab() {
    let _guard = TEST_MUTEX.lock().unwrap();
    setup_in_memory();

    assert_eq!(system::health_check(), "lingox_core:ok");

    let stats = vocab::get_vocab_stats().unwrap();
    assert_eq!(stats.total_words, 12);
    assert_eq!(stats.due_today, 12);
    assert_eq!(stats.mastered_words, 0);

    let queue = vocab::get_today_vocab_queue(20).unwrap();
    assert_eq!(queue.len(), 12);
}

#[test]
fn test_chat_crud_and_cascade_delete() {
    let _guard = TEST_MUTEX.lock().unwrap();
    setup_in_memory();

    let session = chat::create_chat_session(
        "Coffee Shop".to_string(),
        "日常对话".to_string(),
    )
    .unwrap();
    assert_eq!(session.title, "Coffee Shop");

    let msg1 = chat::add_chat_message(
        session.id,
        "user".to_string(),
        "Can I have an oat latte?".to_string(),
        None,
    )
    .unwrap();
    let msg2 = chat::add_chat_message(
        session.id,
        "assistant".to_string(),
        "Sure! What size would you like?".to_string(),
        Some("Natural phrasing!".to_string()),
    )
    .unwrap();

    assert_eq!(msg1.session_id, session.id);
    assert_eq!(msg2.feedback.as_deref(), Some("Natural phrasing!"));

    let messages = chat::get_chat_messages(session.id).unwrap();
    assert_eq!(messages.len(), 2);

    let sessions = chat::list_chat_sessions().unwrap();
    assert_eq!(sessions.len(), 1);

    chat::delete_chat_session(session.id).unwrap();
    assert!(chat::list_chat_sessions().unwrap().is_empty());
    assert!(chat::get_chat_messages(session.id).unwrap().is_empty());
}

#[test]
fn test_translation_crud_and_favorite() {
    let _guard = TEST_MUTEX.lock().unwrap();
    setup_in_memory();

    let record = translation::save_translation_record(
        "zh2en".to_string(),
        "我们需要简化每日复习流程。".to_string(),
        "We need to simplify the daily review flow.".to_string(),
        "We need to streamline the daily review workflow.".to_string(),
        "We need to streamline the daily review workflow.".to_string(),
        "语法正确，建议将 simplify 替换为 streamline 更地道。".to_string(),
        r#"[{"category":"vocabulary","original":"simplify","suggestion":"streamline","qa":{"question":"如何更地道地表达“精简流程”？","answer":"streamline","typingAnswer":"streamline"}}]"#.to_string(),
    )
    .unwrap();
    assert!(!record.is_favorite);
    assert!(record.issues_json.contains("streamline"));

    let fav = translation::toggle_favorite_translation(record.id).unwrap();
    assert!(fav);

    let list = translation::list_translation_records().unwrap();
    assert_eq!(list.len(), 1);
    assert!(list[0].is_favorite);

    translation::delete_translation_record(record.id).unwrap();
    assert!(translation::list_translation_records().unwrap().is_empty());
}

#[test]
fn test_vocab_srs_engine_and_review_submission() {
    let _guard = TEST_MUTEX.lock().unwrap();
    setup_in_memory();

    let queue = vocab::get_today_vocab_queue(5).unwrap();
    let first = &queue[0];

    // Pure SRS calculation checks
    let now = Utc::now();
    let known_step1 = calculate_next_review(first, ReviewRating::Known, now);
    assert_eq!(known_step1.repetitions, 1);
    assert_eq!(known_step1.interval_days, 1.0);
    assert!(!known_step1.requeue_in_session);

    let forgot_step = calculate_next_review(first, ReviewRating::Forgot, now);
    assert_eq!(forgot_step.repetitions, 0);
    assert_eq!(forgot_step.lapse_count, 1);
    assert!(forgot_step.requeue_in_session);

    // Submit Known via SQLite API
    let res = vocab::submit_vocab_review(first.id, ReviewRating::Known).unwrap();
    assert!(!res.requeue_in_session);
    assert_eq!(res.word.repetitions, 1);
    assert_eq!(res.word.familiarity, 1);

    let stats = vocab::get_vocab_stats().unwrap();
    assert_eq!(stats.reviewed_today, 1);
    assert_eq!(stats.due_today, 11);

    // Add custom word and search
    let custom = vocab::add_vocab_word(
        "serendipity".to_string(),
        "/ˌserənˈdɪpəti/".to_string(),
        "n.".to_string(),
        "意外发现珍奇事物的运气".to_string(),
        "Finding this quiet cafe was pure serendipity.".to_string(),
        "找到这家安静的咖啡馆纯属意外之喜。".to_string(),
    )
    .unwrap();
    assert_eq!(custom.word, "serendipity");

    let found = vocab::list_vocab_words(Some("serendip".to_string())).unwrap();
    assert_eq!(found.len(), 1);
}

#[test]
fn test_settings_persistence() {
    let _guard = TEST_MUTEX.lock().unwrap();
    setup_in_memory();

    let defaults = settings::get_settings().unwrap();
    assert_eq!(defaults.daily_new_words, 20);
    assert_eq!(defaults.theme_color, "zinc");

    let updated = AppSettings {
        theme_mode: "dark".to_string(),
        theme_color: "blue".to_string(),
        daily_new_words: 35,
        daily_review_limit: 120,
        auto_play_audio: false,
        ai_base_url: "https://example.com/v1".to_string(),
        ai_api_key: "sk-test-123".to_string(),
        ai_model: "gpt-4.1-mini".to_string(),
    };
    settings::update_settings(updated.clone()).unwrap();

    let loaded = settings::get_settings().unwrap();
    assert_eq!(loaded, updated);
}
