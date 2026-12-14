-- Embedded SQLite Schema for Win64/Win32 Sound Sample Browser
-- Supports WAL mode, FTS5 trigram path/filename search, and packed Float32 vectors
-- (compatible with optional sqlite-vec vec0 virtual tables + native Pascal fallback).

PRAGMA foreign_keys = ON;

CREATE TABLE IF NOT EXISTS schema_meta (
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS catalogs (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT UNIQUE NOT NULL COLLATE NOCASE,
    description TEXT NOT NULL DEFAULT '',
    cover_path TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE TABLE IF NOT EXISTS catalog_rules (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    catalog_id INTEGER NOT NULL REFERENCES catalogs(id) ON DELETE CASCADE,
    pattern TEXT NOT NULL,
    match_target TEXT NOT NULL DEFAULT 'both', -- 'path', 'filename', 'both'
    is_regex INTEGER NOT NULL DEFAULT 0,
    priority INTEGER NOT NULL DEFAULT 100
);

CREATE TABLE IF NOT EXISTS folders (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    parent_id INTEGER REFERENCES folders(id) ON DELETE CASCADE,
    root_name TEXT NOT NULL,
    folder_name TEXT NOT NULL,
    full_path TEXT UNIQUE NOT NULL COLLATE NOCASE,
    virtual_path TEXT NOT NULL,
    cover_path TEXT NOT NULL DEFAULT ''
);

CREATE INDEX IF NOT EXISTS idx_folders_parent ON folders(parent_id);
CREATE INDEX IF NOT EXISTS idx_folders_virtual ON folders(virtual_path);

CREATE TABLE IF NOT EXISTS samples (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    folder_id INTEGER NOT NULL REFERENCES folders(id) ON DELETE CASCADE,
    file_name TEXT NOT NULL COLLATE NOCASE,
    full_path TEXT UNIQUE NOT NULL COLLATE NOCASE,
    virtual_path TEXT NOT NULL,
    file_ext TEXT NOT NULL COLLATE NOCASE,
    file_size INTEGER NOT NULL DEFAULT 0,
    file_mtime INTEGER NOT NULL DEFAULT 0,
    file_hash TEXT NOT NULL DEFAULT '',

    -- Audio technical specs
    duration_ms INTEGER NOT NULL DEFAULT 0,
    sample_rate INTEGER NOT NULL DEFAULT 0,
    channels INTEGER NOT NULL DEFAULT 0,
    bit_depth INTEGER NOT NULL DEFAULT 0,

    -- Musical / Loopcloud metadata
    genre TEXT NOT NULL DEFAULT '' COLLATE NOCASE,
    instrument TEXT NOT NULL DEFAULT '' COLLATE NOCASE,
    musical_key TEXT NOT NULL DEFAULT '' COLLATE NOCASE,
    bpm REAL NOT NULL DEFAULT 0,
    sample_type TEXT NOT NULL DEFAULT 'unknown' COLLATE NOCASE, -- 'loop', 'one_shot', 'unknown'
    tags TEXT NOT NULL DEFAULT '' COLLATE NOCASE,

    -- Visual preview & cached waveform envelope (512 min/max Int8 pairs = 1024 bytes)
    cover_path TEXT NOT NULL DEFAULT '',
    waveform_peaks BLOB,

    -- Packed Float32 vectors (Single array)
    text_embedding BLOB,   -- 256 x Single (1024 bytes)
    audio_embedding BLOB,  -- 64 x Single (256 bytes)

    created_at TEXT NOT NULL DEFAULT (datetime('now')),
    updated_at TEXT NOT NULL DEFAULT (datetime('now'))
);

CREATE INDEX IF NOT EXISTS idx_samples_folder ON samples(folder_id);
CREATE INDEX IF NOT EXISTS idx_samples_genre ON samples(genre);
CREATE INDEX IF NOT EXISTS idx_samples_instrument ON samples(instrument);
CREATE INDEX IF NOT EXISTS idx_samples_key ON samples(musical_key);
CREATE INDEX IF NOT EXISTS idx_samples_bpm ON samples(bpm);
CREATE INDEX IF NOT EXISTS idx_samples_type ON samples(sample_type);
CREATE INDEX IF NOT EXISTS idx_samples_ext ON samples(file_ext);
CREATE INDEX IF NOT EXISTS idx_samples_hash ON samples(file_hash);
CREATE INDEX IF NOT EXISTS idx_samples_name_dur ON samples(file_name, duration_ms);

CREATE TABLE IF NOT EXISTS sample_catalogs (
    sample_id INTEGER NOT NULL REFERENCES samples(id) ON DELETE CASCADE,
    catalog_id INTEGER NOT NULL REFERENCES catalogs(id) ON DELETE CASCADE,
    matched_by TEXT NOT NULL DEFAULT 'auto',
    PRIMARY KEY (sample_id, catalog_id)
);

CREATE INDEX IF NOT EXISTS idx_sample_catalogs_cat ON sample_catalogs(catalog_id);
