use anyhow::{anyhow, Result};
use rusqlite::Connection;
use std::sync::{LazyLock, Mutex};

pub mod migrations;

static DB_CONN: LazyLock<Mutex<Option<Connection>>> = LazyLock::new(|| Mutex::new(None));

/// Initializes a persistent SQLite database at `db_path` and runs migrations.
pub fn init_db(db_path: &str) -> Result<()> {
    let conn = Connection::open(db_path)?;
    migrations::run_migrations(&conn)?;
    let mut guard = DB_CONN
        .lock()
        .map_err(|e| anyhow!("Database mutex poisoned: {e}"))?;
    *guard = Some(conn);
    Ok(())
}

/// Initializes an in-memory SQLite database (primarily for tests).
pub fn init_in_memory() -> Result<()> {
    let conn = Connection::open_in_memory()?;
    migrations::run_migrations(&conn)?;
    let mut guard = DB_CONN
        .lock()
        .map_err(|e| anyhow!("Database mutex poisoned: {e}"))?;
    *guard = Some(conn);
    Ok(())
}

/// Executes a closure with an exclusive reference to the initialized SQLite connection.
pub fn with_conn<F, T>(f: F) -> Result<T>
where
    F: FnOnce(&Connection) -> Result<T>,
{
    let guard = DB_CONN
        .lock()
        .map_err(|e| anyhow!("Database mutex poisoned: {e}"))?;
    let conn = guard
        .as_ref()
        .ok_or_else(|| anyhow!("Database not initialized; call init_database first"))?;
    f(conn)
}
