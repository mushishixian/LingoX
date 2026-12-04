use chrono::{DateTime, Duration, Utc};

use crate::domain::models::{ReviewRating, VocabWord};

#[derive(Debug, Clone, PartialEq)]
pub struct SrsUpdate {
    pub familiarity: i32,
    pub ease_factor: f64,
    pub interval_days: f64,
    pub repetitions: i32,
    pub lapse_count: i32,
    pub next_review_at: DateTime<Utc>,
    pub requeue_in_session: bool,
}

/// Calculates the next MaiMemo-style spaced repetition state for a vocabulary card.
pub fn calculate_next_review(
    word: &VocabWord,
    rating: ReviewRating,
    now: DateTime<Utc>,
) -> SrsUpdate {
    match rating {
        ReviewRating::Known => {
            let repetitions = word.repetitions + 1;
            let familiarity = (word.familiarity + 1).min(5);
            let ease_factor = (word.ease_factor + 0.1).min(3.0);
            let interval_days = match repetitions {
                1 => 1.0,
                2 => 3.0,
                3 => 7.0,
                _ => (word.interval_days.max(1.0) * ease_factor).round().min(180.0),
            };
            let next_review_at = now + Duration::seconds((interval_days * 86400.0) as i64);

            SrsUpdate {
                familiarity,
                ease_factor,
                interval_days,
                repetitions,
                lapse_count: word.lapse_count,
                next_review_at,
                requeue_in_session: false,
            }
        }
        ReviewRating::Fuzzy => {
            let ease_factor = (word.ease_factor - 0.15).max(1.3);
            let interval_days = 0.5;
            let next_review_at = now + Duration::hours(12);

            SrsUpdate {
                familiarity: word.familiarity.max(1),
                ease_factor,
                interval_days,
                repetitions: word.repetitions,
                lapse_count: word.lapse_count,
                next_review_at,
                requeue_in_session: true,
            }
        }
        ReviewRating::Forgot => {
            let ease_factor = (word.ease_factor - 0.2).max(1.3);
            let familiarity = word.familiarity.saturating_sub(1);
            let interval_days = 0.0;
            let next_review_at = now + Duration::minutes(10);

            SrsUpdate {
                familiarity,
                ease_factor,
                interval_days,
                repetitions: 0,
                lapse_count: word.lapse_count + 1,
                next_review_at,
                requeue_in_session: true,
            }
        }
    }
}
