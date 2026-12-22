//! Async SQLite storage with the same on-disk schema as the Dart
//! `SqliteLocalStore` (JSON row tables + meta + sync-map tables, schema
//! version 10), so an existing `lingox.db` opens unchanged. All functions
//! are async: flutter_rust_bridge runs them on its thread pool, keeping
//! serialization, diffing and SQLite writes off the UI isolate. A global
//! mutex serializes callers; Dart additionally chains writes in order.

use anyhow::{anyhow, Result};
use rusqlite::types::Value as SqlValue;
use rusqlite::{Connection, Transaction};
use serde_json::Value as JsonValue;
use std::collections::HashMap;
use std::sync::{LazyLock, Mutex};

const SCHEMA_VERSION: i64 = 10;

/// Collections (table names) in the Dart store's schema, in load order.
const COLLECTIONS: &[&str] = &[
    "sessions",
    "messages",
    "translations",
    "translation_prompts",
    "ai_queries",
    "vocab",
    "cards",
    "confusable_progress",
    "phrase_progress",
    "irregular_progress",
    "grammar_progress",
    "maimemo_sticking",
    "maimemo_parked",
    "word_ai_info",
    "word_ai_enrich",
    "word_ai_mnemonic",
    "word_ai_supplement",
    "maimemo_sessions",
];

/// Index columns copied from the row JSON, per collection (mirrors the
/// Dart `_rowTables` extras).
fn extra_columns(collection: &str) -> &'static [&'static str] {
    match collection {
        "messages" => &["session_id"],
        "cards" => &["next_review_at"],
        _ => &[],
    }
}

const DDL: &[&str] = &[
    "CREATE TABLE IF NOT EXISTS sessions (id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, json TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS messages (id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, session_id INTEGER, json TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS messages_session ON messages (session_id, pos)",
    "CREATE TABLE IF NOT EXISTS translations (id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, json TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS translation_prompts (id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, json TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS ai_queries (id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, json TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS vocab (id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, json TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS cards (id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, next_review_at TEXT, json TEXT NOT NULL)",
    "CREATE INDEX IF NOT EXISTS cards_next_review ON cards (next_review_at)",
    "CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT)",
    "CREATE TABLE IF NOT EXISTS entity_keys (local_key TEXT PRIMARY KEY, sync_key TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS sync_entities (composite TEXT PRIMARY KEY, entity_key TEXT NOT NULL, updated_at TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS tombstones (composite TEXT PRIMARY KEY, deleted_at TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS synced_versions (composite TEXT PRIMARY KEY, client_updated_at TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS confusable_progress (id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, json TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS phrase_progress (id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, json TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS irregular_progress (id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, json TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS grammar_progress (id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, json TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS maimemo_sticking (id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, json TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS maimemo_parked (id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, json TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS word_ai_info (id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, json TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS maimemo_sessions (id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, json TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS word_ai_enrich (id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, json TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS word_ai_mnemonic (id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, json TEXT NOT NULL)",
    "CREATE TABLE IF NOT EXISTS word_ai_supplement (id TEXT PRIMARY KEY, pos INTEGER NOT NULL, updated_at TEXT, json TEXT NOT NULL)",
];

const MAP_TABLES: &[&str] = &[
    "entity_keys",
    "sync_entities",
    "tombstones",
    "synced_versions",
];

#[derive(Clone)]
struct RowState {
    pos: i64,
    json: String,
}

struct StorageState {
    conn: Connection,
    // collection -> id -> row state (readable rows only, like the Dart store)
    rows: HashMap<String, HashMap<String, RowState>>,
    meta: HashMap<String, String>,
    // table -> key -> value
    maps: HashMap<String, HashMap<String, String>>,
}

static STORAGE: LazyLock<Mutex<Option<StorageState>>> = LazyLock::new(|| Mutex::new(None));

fn lock() -> Result<std::sync::MutexGuard<'static, Option<StorageState>>> {
    STORAGE
        .lock()
        .map_err(|e| anyhow!("storage mutex poisoned: {e}"))
}

fn with_state<F, T>(f: F) -> Result<T>
where
    F: FnOnce(&mut StorageState) -> Result<T>,
{
    let mut guard = lock()?;
    let state = guard
        .as_mut()
        .ok_or_else(|| anyhow!("storage not initialized; call storage_init first"))?;
    f(state)
}

type Caches = (
    HashMap<String, HashMap<String, RowState>>,
    HashMap<String, String>,
    HashMap<String, HashMap<String, String>>,
);

fn read_caches(conn: &Connection) -> Result<Caches> {
    let mut rows: HashMap<String, HashMap<String, RowState>> = HashMap::new();
    for collection in COLLECTIONS {
        let sql = row_select_sql(collection);
        let json_index = 3 + extra_columns(collection).len();
        let mut stmt = conn.prepare(&sql)?;
        let mut cache: HashMap<String, RowState> = HashMap::new();
        let iter = stmt.query_map([], |r| {
            let id: String = r.get(0)?;
            let pos: i64 = r.get(1)?;
            let json: String = r.get(json_index)?;
            Ok((id, pos, json))
        })?;
        for item in iter {
            let (id, pos, json) = item?;
            // Skip unreadable rows: left in the DB, out of the cache, so a
            // later save does not delete a row it could not read (the Dart
            // store behaves the same way).
            if serde_json::from_str::<JsonValue>(&json).is_err() {
                continue;
            }
            cache.insert(id, RowState { pos, json });
        }
        rows.insert(collection.to_string(), cache);
    }
    let mut meta = HashMap::new();
    {
        let mut stmt = conn.prepare("SELECT key, value FROM meta")?;
        let iter = stmt.query_map([], |r| {
            let k: String = r.get(0)?;
            let v: Option<String> = r.get(1)?;
            Ok((k, v))
        })?;
        for item in iter {
            let (k, v) = item?;
            if let Some(v) = v {
                meta.insert(k, v);
            }
        }
    }
    let mut maps: HashMap<String, HashMap<String, String>> = HashMap::new();
    for table in MAP_TABLES {
        let (kcol, vcol) = map_columns(table);
        let sql = format!("SELECT {kcol}, {vcol} FROM {table}");
        let mut stmt = conn.prepare(&sql)?;
        let mut map: HashMap<String, String> = HashMap::new();
        let iter = stmt.query_map([], |r| {
            let k: String = r.get(0)?;
            let v: String = r.get(1)?;
            Ok((k, v))
        })?;
        for item in iter {
            let (k, v) = item?;
            map.insert(k, v);
        }
        maps.insert(table.to_string(), map);
    }
    Ok((rows, meta, maps))
}

fn row_select_sql(collection: &str) -> String {
    // Column layout: id(0), pos(1), updated_at(2), extras...(3..), json(last).
    // read_caches reads json at fixed index 4 only when there are no extras;
    // handle extras by selecting json both as `json` and reading by name via
    // a trailing computed column is overkill — select explicit list and let
    // callers below use the matching index.
    let extras = extra_columns(collection);
    let mut cols = vec!["id", "pos", "updated_at"];
    cols.extend_from_slice(extras);
    cols.push("json");
    format!("SELECT {} FROM {} ORDER BY pos", cols.join(", "), collection)
}

fn map_columns(table: &str) -> (&'static str, &'static str) {
    match table {
        "entity_keys" => ("local_key", "sync_key"),
        "sync_entities" => ("composite", "updated_at"),
        "tombstones" => ("composite", "deleted_at"),
        _ => ("composite", "client_updated_at"),
    }
}

fn after_bar(composite: &str) -> &str {
    match composite.find('|') {
        Some(i) => &composite[i + 1..],
        None => composite,
    }
}

fn upsert_sql(collection: &str) -> String {
    let extras = extra_columns(collection);
    let mut cols = vec!["id", "pos", "updated_at"];
    cols.extend_from_slice(extras);
    cols.push("json");
    let marks = vec!["?"; cols.len()].join(", ");
    format!(
        "INSERT OR REPLACE INTO {} ({}) VALUES ({})",
        collection,
        cols.join(", "),
        marks
    )
}

fn map_upsert_sql(table: &str) -> String {
    match table {
        "entity_keys" => "INSERT OR REPLACE INTO entity_keys (local_key, sync_key) VALUES (?, ?)"
            .to_string(),
        "sync_entities" => {
            "INSERT OR REPLACE INTO sync_entities (composite, entity_key, updated_at) VALUES (?, ?, ?)"
                .to_string()
        }
        "tombstones" => {
            "INSERT OR REPLACE INTO tombstones (composite, deleted_at) VALUES (?, ?)".to_string()
        }
        _ => "INSERT OR REPLACE INTO synced_versions (composite, client_updated_at) VALUES (?, ?)"
            .to_string(),
    }
}

fn map_delete_sql(table: &str) -> String {
    let (kcol, _) = map_columns(table);
    format!("DELETE FROM {} WHERE {} = ?", table, kcol)
}

#[derive(Clone)]
pub struct StorageRowInput {
    pub id: String,
    pub json: String,
    pub updated_at: Option<String>,
    pub extra: Vec<Option<String>>,
}

#[derive(Clone)]
pub struct StorageCollection {
    pub collection: String,
    pub rows: Vec<StorageRowInput>,
}

#[derive(Clone)]
pub struct StorageMetaSnapshot {
    pub settings: Option<String>,
    pub next_id: Option<String>,
    pub anki_deletions: Option<String>,
    pub device_id: String,
    pub last_remote_cursor: String,
}

#[derive(Clone)]
pub struct StorageSnapshotData {
    pub collections: Vec<StorageCollection>,
    pub meta: StorageMetaSnapshot,
    pub entity_keys: Vec<(String, String)>,
    pub sync_entities: Vec<(String, String)>,
    pub tombstones: Vec<(String, String)>,
    pub synced_versions: Vec<(String, String)>,
}

fn row_params(
    collection: &str,
    id: &str,
    pos: i64,
    row: &StorageRowInput,
) -> Vec<SqlValue> {
    let _ = collection;
    let mut params: Vec<SqlValue> = vec![
        SqlValue::Text(id.to_string()),
        SqlValue::Integer(pos),
        row.updated_at
            .clone()
            .map(SqlValue::Text)
            .unwrap_or(SqlValue::Null),
    ];
    for e in &row.extra {
        params.push(e.clone().map(SqlValue::Text).unwrap_or(SqlValue::Null));
    }
    params.push(SqlValue::Text(row.json.clone()));
    params
}

fn exec_ops(tx: &Transaction, ops: &[(String, Vec<SqlValue>)]) -> Result<()> {
    for (sql, params) in ops {
        let mut stmt = tx.prepare(sql)?;
        let refs: Vec<&dyn rusqlite::types::ToSql> = params
            .iter()
            .map(|p| p as &dyn rusqlite::types::ToSql)
            .collect();
        stmt.execute(rusqlite::params_from_iter(refs))?;
    }
    Ok(())
}

pub async fn storage_init(db_path: String) -> Result<()> {
    let conn = Connection::open(&db_path)?;
    conn.execute_batch(
        "PRAGMA busy_timeout = 3000; PRAGMA foreign_keys = ON; PRAGMA synchronous = NORMAL; PRAGMA journal_mode = WAL;",
    )?;
    for ddl in DDL {
        conn.execute_batch(ddl)?;
    }
    let version: i64 = conn.query_row("PRAGMA user_version", [], |r| r.get(0))?;
    if version < SCHEMA_VERSION {
        conn.pragma_update(None, "user_version", SCHEMA_VERSION)?;
    }
    let (rows, meta, maps) = read_caches(&conn)?;
    let state = StorageState {
        conn,
        rows,
        meta,
        maps,
    };
    let mut guard = lock()?;
    *guard = Some(state);
    Ok(())
}

pub async fn storage_close() -> Result<()> {
    let mut guard = lock()?;
    *guard = None;
    Ok(())
}

pub async fn storage_load_snapshot() -> Result<StorageSnapshotData> {
    with_state(|state| {
        let mut collections = Vec::new();
        for name in COLLECTIONS {
            let cache = &state.rows[*name];
            let mut rows: Vec<(&String, &RowState)> = cache.iter().collect();
            rows.sort_by_key(|(_, r)| r.pos);
            collections.push(StorageCollection {
                collection: name.to_string(),
                rows: rows
                    .iter()
                    .map(|(id, r)| StorageRowInput {
                        id: (*id).clone(),
                        json: r.json.clone(),
                        updated_at: None,
                        extra: vec![],
                    })
                    .collect(),
            });
        }
        let get = |k: &str| state.meta.get(k).cloned();
        let pairs = |table: &str| -> Vec<(String, String)> {
            let mut v: Vec<(String, String)> =
                state.maps[table].iter().map(|(k, v)| (k.clone(), v.clone())).collect();
            v.sort();
            v
        };
        Ok(StorageSnapshotData {
            collections,
            meta: StorageMetaSnapshot {
                settings: get("settings"),
                next_id: get("next_id"),
                anki_deletions: get("anki_deletions"),
                device_id: get("device_id").unwrap_or_default(),
                last_remote_cursor: get("last_remote_cursor").unwrap_or_default(),
            },
            entity_keys: pairs("entity_keys"),
            sync_entities: pairs("sync_entities"),
            tombstones: pairs("tombstones"),
            synced_versions: pairs("synced_versions"),
        })
    })
}

pub async fn storage_write_snapshot(data: StorageSnapshotData) -> Result<()> {
    with_state(|state| {
        let mut ops: Vec<(String, Vec<SqlValue>)> = Vec::new();
        let mut next_rows: HashMap<String, HashMap<String, RowState>> = HashMap::new();
        for coll in &data.collections {
            if !COLLECTIONS.contains(&coll.collection.as_str()) {
                continue;
            }
            let before = &state.rows[coll.collection.as_str()];
            let mut after: HashMap<String, RowState> = HashMap::new();
            for (pos, row) in coll.rows.iter().enumerate() {
                let pos = pos as i64;
                let old = before.get(&row.id);
                if old.map(|o| o.json != row.json).unwrap_or(true) {
                    ops.push((
                        upsert_sql(&coll.collection),
                        row_params(&coll.collection, &row.id, pos, row),
                    ));
                } else if old.map(|o| o.pos != pos).unwrap_or(false) {
                    ops.push((
                        format!(
                            "UPDATE {} SET pos = ? WHERE id = ?",
                            coll.collection
                        ),
                        vec![SqlValue::Integer(pos), SqlValue::Text(row.id.clone())],
                    ));
                }
                after.insert(
                    row.id.clone(),
                    RowState {
                        pos,
                        json: row.json.clone(),
                    },
                );
            }
            for id in before.keys() {
                if !after.contains_key(id) {
                    ops.push((
                        format!("DELETE FROM {} WHERE id = ?", coll.collection),
                        vec![SqlValue::Text(id.clone())],
                    ));
                }
            }
            next_rows.insert(coll.collection.clone(), after);
        }
        // Collections absent from the input keep their cached state (the
        // Dart store always sends all of them; be conservative anyway).
        for name in COLLECTIONS {
            next_rows
                .entry(name.to_string())
                .or_insert_with(|| state.rows[*name].clone());
        }
        // Meta diff (mirrors the Dart _plan: keys only in the cache go).
        let mut next_meta: HashMap<String, String> = HashMap::new();
        if let Some(v) = &data.meta.settings {
            next_meta.insert("settings".into(), v.clone());
        }
        if let Some(v) = &data.meta.next_id {
            next_meta.insert("next_id".into(), v.clone());
        }
        if let Some(v) = &data.meta.anki_deletions {
            next_meta.insert("anki_deletions".into(), v.clone());
        }
        next_meta.insert("device_id".into(), data.meta.device_id.clone());
        next_meta.insert(
            "last_remote_cursor".into(),
            data.meta.last_remote_cursor.clone(),
        );
        for k in state.meta.keys() {
            if !next_meta.contains_key(k) {
                ops.push((
                    "DELETE FROM meta WHERE key = ?".into(),
                    vec![SqlValue::Text(k.clone())],
                ));
            }
        }
        for (k, v) in &next_meta {
            if state.meta.get(k) != Some(v) {
                ops.push((
                    "INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)".into(),
                    vec![SqlValue::Text(k.clone()), SqlValue::Text(v.clone())],
                ));
            }
        }
        // Map tables: full replace diff.
        let incoming: [(&str, &Vec<(String, String)>); 4] = [
            ("entity_keys", &data.entity_keys),
            ("sync_entities", &data.sync_entities),
            ("tombstones", &data.tombstones),
            ("synced_versions", &data.synced_versions),
        ];
        let mut next_maps: HashMap<String, HashMap<String, String>> = HashMap::new();
        for (table, entries) in incoming {
            let before = &state.maps[table];
            let after: HashMap<String, String> = entries.iter().cloned().collect();
            for k in before.keys() {
                if !after.contains_key(k) {
                    ops.push((
                        map_delete_sql(table),
                        vec![SqlValue::Text(k.clone())],
                    ));
                }
            }
            for (k, v) in &after {
                if before.get(k) != Some(v) {
                    let params = map_params(table, k, v);
                    ops.push((map_upsert_sql(table), params));
                }
            }
            next_maps.insert(table.to_string(), after);
        }
        if !ops.is_empty() {
            let tx = state.conn.transaction()?;
            exec_ops(&tx, &ops)?;
            tx.commit()?;
        }
        state.rows = next_rows;
        state.meta = next_meta;
        state.maps = next_maps;
        Ok(())
    })
}

fn map_params(table: &str, k: &str, v: &str) -> Vec<SqlValue> {
    if table == "sync_entities" {
        vec![
            SqlValue::Text(k.to_string()),
            SqlValue::Text(after_bar(k).to_string()),
            SqlValue::Text(v.to_string()),
        ]
    } else {
        vec![SqlValue::Text(k.to_string()), SqlValue::Text(v.to_string())]
    }
}

pub async fn storage_write_rows(
    collection: String,
    rows: Vec<StorageRowInput>,
    entity_keys: Vec<(String, String)>,
    entity_updated_at: Vec<(String, String)>,
    tombstone_removals: Vec<String>,
) -> Result<bool> {
    if !COLLECTIONS.contains(&collection.as_str()) {
        return Ok(false);
    }
    with_state(|state| {
        let rows_cache = state.rows.entry(collection.clone()).or_default();
        let mut max_pos: i64 = rows_cache.values().map(|r| r.pos).max().unwrap_or(-1);
        let mut ops: Vec<(String, Vec<SqlValue>)> = Vec::new();
        let mut pending: HashMap<String, RowState> = HashMap::new();
        for row in &rows {
            let old = pending.get(&row.id).or_else(|| rows_cache.get(&row.id));
            if old.map(|o| o.json == row.json).unwrap_or(false) {
                continue;
            }
            let pos = match old {
                Some(o) => o.pos,
                None => {
                    max_pos += 1;
                    max_pos
                }
            };
            ops.push((
                upsert_sql(&collection),
                row_params(&collection, &row.id, pos, row),
            ));
            pending.insert(
                row.id.clone(),
                RowState {
                    pos,
                    json: row.json.clone(),
                },
            );
        }
        let mut pending_maps: HashMap<String, HashMap<String, String>> = HashMap::new();
        let mut plan_map = |table: &str, entries: &[(String, String)], ops: &mut Vec<(String, Vec<SqlValue>)>| {
            let before = &state.maps[table];
            let pending_map = pending_maps.entry(table.to_string()).or_default();
            for (k, v) in entries {
                if pending_map.get(k).or_else(|| before.get(k)) != Some(v) {
                    ops.push((map_upsert_sql(table), map_params(table, k, v)));
                    pending_map.insert(k.clone(), v.clone());
                }
            }
        };
        plan_map("entity_keys", &entity_keys, &mut ops);
        plan_map("sync_entities", &entity_updated_at, &mut ops);
        let mut tombstone_deletes: Vec<String> = Vec::new();
        {
            let before = &state.maps["tombstones"];
            for k in &tombstone_removals {
                if before.contains_key(k) && !tombstone_deletes.contains(k) {
                    ops.push((
                        map_delete_sql("tombstones"),
                        vec![SqlValue::Text(k.clone())],
                    ));
                    tombstone_deletes.push(k.clone());
                }
            }
        }
        if !ops.is_empty() {
            let tx = state.conn.transaction()?;
            exec_ops(&tx, &ops)?;
            tx.commit()?;
        }
        rows_cache.extend(pending);
        for (table, entries) in pending_maps {
            state.maps.entry(table).or_default().extend(entries);
        }
        if !tombstone_deletes.is_empty() {
            let tomb = state.maps.entry("tombstones".to_string()).or_default();
            for k in &tombstone_deletes {
                tomb.remove(k);
            }
        }
        Ok(true)
    })
}
