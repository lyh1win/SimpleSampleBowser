unit uSqliteDatabase;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, SyncObjs, uSqlite3Api;

type
  TSqliteDatabase = class
  private
    FDb: PSQLite3;
    FLock: TCriticalSection;
    FDbPath: string;
    FFts5Enabled: Boolean;
    FFts5Trigram: Boolean;
    FVec0Loaded: Boolean;
    procedure InitPragmas;
    procedure InitSchema;
    procedure TryLoadVec0(const Vec0Path: string);
  public
    constructor Create;
    destructor Destroy; override;

    function Open(const ADbPath: string; const Vec0DllPath: string = '';
      const SqliteDllPath: string = ''): Boolean;
    procedure Close;

    procedure Lock;
    procedure Unlock;

    function ExecSQL(const SQL: string): Boolean;
    function Prepare(const SQL: string): PSQLite3Stmt;
    function LastInsertRowId: Int64;
    function LastErrorMessage: string;

    procedure BeginTransaction;
    procedure Commit;
    procedure Rollback;

    property Handle: PSQLite3 read FDb;
    property DbPath: string read FDbPath;
    property Fts5Enabled: Boolean read FFts5Enabled;
    property Fts5Trigram: Boolean read FFts5Trigram;
    property Vec0Loaded: Boolean read FVec0Loaded;
  end;

implementation

const
  CORE_SCHEMA_SQL =
    'PRAGMA foreign_keys = ON;' + LineEnding +
    'CREATE TABLE IF NOT EXISTS schema_meta (' +
    '  key TEXT PRIMARY KEY,' +
    '  value TEXT NOT NULL' +
    ');' + LineEnding +
    'CREATE TABLE IF NOT EXISTS catalogs (' +
    '  id INTEGER PRIMARY KEY AUTOINCREMENT,' +
    '  name TEXT UNIQUE NOT NULL COLLATE NOCASE,' +
    '  description TEXT NOT NULL DEFAULT '''',' +
    '  cover_path TEXT NOT NULL DEFAULT '''',' +
    '  created_at TEXT NOT NULL DEFAULT (datetime(''now''))' +
    ');' + LineEnding +
    'CREATE TABLE IF NOT EXISTS catalog_rules (' +
    '  id INTEGER PRIMARY KEY AUTOINCREMENT,' +
    '  catalog_id INTEGER NOT NULL REFERENCES catalogs(id) ON DELETE CASCADE,' +
    '  pattern TEXT NOT NULL,' +
    '  match_target TEXT NOT NULL DEFAULT ''both'',' +
    '  is_regex INTEGER NOT NULL DEFAULT 0,' +
    '  priority INTEGER NOT NULL DEFAULT 100' +
    ');' + LineEnding +
    'CREATE TABLE IF NOT EXISTS folders (' +
    '  id INTEGER PRIMARY KEY AUTOINCREMENT,' +
    '  parent_id INTEGER REFERENCES folders(id) ON DELETE CASCADE,' +
    '  root_name TEXT NOT NULL,' +
    '  folder_name TEXT NOT NULL,' +
    '  full_path TEXT UNIQUE NOT NULL COLLATE NOCASE,' +
    '  virtual_path TEXT NOT NULL,' +
    '  cover_path TEXT NOT NULL DEFAULT ''''' +
    ');' + LineEnding +
    'CREATE INDEX IF NOT EXISTS idx_folders_parent ON folders(parent_id);' + LineEnding +
    'CREATE INDEX IF NOT EXISTS idx_folders_virtual ON folders(virtual_path);' + LineEnding +
    'CREATE TABLE IF NOT EXISTS samples (' +
    '  id INTEGER PRIMARY KEY AUTOINCREMENT,' +
    '  folder_id INTEGER NOT NULL REFERENCES folders(id) ON DELETE CASCADE,' +
    '  file_name TEXT NOT NULL COLLATE NOCASE,' +
    '  full_path TEXT UNIQUE NOT NULL COLLATE NOCASE,' +
    '  virtual_path TEXT NOT NULL,' +
    '  file_ext TEXT NOT NULL COLLATE NOCASE,' +
    '  file_size INTEGER NOT NULL DEFAULT 0,' +
    '  file_mtime INTEGER NOT NULL DEFAULT 0,' +
    '  file_hash TEXT NOT NULL DEFAULT '''',' +
    '  duration_ms INTEGER NOT NULL DEFAULT 0,' +
    '  sample_rate INTEGER NOT NULL DEFAULT 0,' +
    '  channels INTEGER NOT NULL DEFAULT 0,' +
    '  bit_depth INTEGER NOT NULL DEFAULT 0,' +
    '  genre TEXT NOT NULL DEFAULT '''' COLLATE NOCASE,' +
    '  instrument TEXT NOT NULL DEFAULT '''' COLLATE NOCASE,' +
    '  musical_key TEXT NOT NULL DEFAULT '''' COLLATE NOCASE,' +
    '  bpm REAL NOT NULL DEFAULT 0,' +
    '  sample_type TEXT NOT NULL DEFAULT ''unknown'' COLLATE NOCASE,' +
    '  tags TEXT NOT NULL DEFAULT '''' COLLATE NOCASE,' +
    '  cover_path TEXT NOT NULL DEFAULT '''',' +
    '  waveform_peaks BLOB,' +
    '  text_embedding BLOB,' +
    '  audio_embedding BLOB,' +
    '  created_at TEXT NOT NULL DEFAULT (datetime(''now'')),' +
    '  updated_at TEXT NOT NULL DEFAULT (datetime(''now''))' +
    ');' + LineEnding +
    'CREATE INDEX IF NOT EXISTS idx_samples_folder ON samples(folder_id);' + LineEnding +
    'CREATE INDEX IF NOT EXISTS idx_samples_genre ON samples(genre);' + LineEnding +
    'CREATE INDEX IF NOT EXISTS idx_samples_instrument ON samples(instrument);' + LineEnding +
    'CREATE INDEX IF NOT EXISTS idx_samples_key ON samples(musical_key);' + LineEnding +
    'CREATE INDEX IF NOT EXISTS idx_samples_bpm ON samples(bpm);' + LineEnding +
    'CREATE INDEX IF NOT EXISTS idx_samples_type ON samples(sample_type);' + LineEnding +
    'CREATE INDEX IF NOT EXISTS idx_samples_ext ON samples(file_ext);' + LineEnding +
    'CREATE TABLE IF NOT EXISTS sample_catalogs (' +
    '  sample_id INTEGER NOT NULL REFERENCES samples(id) ON DELETE CASCADE,' +
    '  catalog_id INTEGER NOT NULL REFERENCES catalogs(id) ON DELETE CASCADE,' +
    '  matched_by TEXT NOT NULL DEFAULT ''auto'',' +
    '  PRIMARY KEY (sample_id, catalog_id)' +
    ');' + LineEnding +
    'CREATE INDEX IF NOT EXISTS idx_sample_catalogs_cat ON sample_catalogs(catalog_id);';

constructor TSqliteDatabase.Create;
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FDb := nil;
  FFts5Enabled := False;
  FFts5Trigram := False;
  FVec0Loaded := False;
end;

destructor TSqliteDatabase.Destroy;
begin
  Close;
  FLock.Free;
  inherited Destroy;
end;

function TSqliteDatabase.Open(const ADbPath: string; const Vec0DllPath: string;
  const SqliteDllPath: string): Boolean;
var
  Dir: string;
  RC: Integer;
begin
  Result := False;
  if not LoadSqliteLibrary(SqliteDllPath) then
    {$IFDEF WINDOWS}
    raise Exception.Create('Failed to load sqlite3.dll. Place matching sqlite3.dll next to the executable.');
    {$ELSE}
    raise Exception.Create('Failed to load libsqlite3.so. Install libsqlite3-0 or place libsqlite3.so next to the executable.');
    {$ENDIF}

  Close;
  FDbPath := ADbPath;
  Dir := ExtractFileDir(ADbPath);
  if (Dir <> '') and not DirectoryExists(Dir) then
    ForceDirectories(Dir);

  RC := sqlite3_open_v2(PAnsiChar(ADbPath), FDb,
    SQLITE_OPEN_READWRITE or SQLITE_OPEN_CREATE or SQLITE_OPEN_FULLMUTEX, nil);
  if (RC <> SQLITE_OK) or (FDb = nil) then
    raise Exception.Create('Unable to open SQLite database: ' + LastErrorMessage);

  sqlite3_busy_timeout(FDb, 5000);
  InitPragmas;
  InitSchema;
  TryLoadVec0(Vec0DllPath);
  Result := True;
end;

procedure TSqliteDatabase.Close;
begin
  if FDb <> nil then
  begin
    sqlite3_close_v2(FDb);
    FDb := nil;
  end;
  FFts5Enabled := False;
  FFts5Trigram := False;
  FVec0Loaded := False;
end;

procedure TSqliteDatabase.Lock;
begin
  FLock.Enter;
end;

procedure TSqliteDatabase.Unlock;
begin
  FLock.Leave;
end;

procedure TSqliteDatabase.InitPragmas;
begin
  ExecSQL('PRAGMA journal_mode = WAL;');
  ExecSQL('PRAGMA synchronous = NORMAL;');
  ExecSQL('PRAGMA foreign_keys = ON;');
  ExecSQL('PRAGMA cache_size = -32000;');
  ExecSQL('PRAGMA temp_store = MEMORY;');
end;

procedure TSqliteDatabase.InitSchema;
begin
  if not ExecSQL(CORE_SCHEMA_SQL) then
    raise Exception.Create('Schema initialization failed: ' + LastErrorMessage);

  // Safe schema migrations for existing libraries
  ExecSQL('ALTER TABLE samples ADD COLUMN file_hash TEXT NOT NULL DEFAULT '''';');
  ExecSQL('ALTER TABLE samples ADD COLUMN tags TEXT NOT NULL DEFAULT '''';');
  ExecSQL('CREATE INDEX IF NOT EXISTS idx_samples_hash ON samples(file_hash);');
  ExecSQL('CREATE INDEX IF NOT EXISTS idx_samples_name_dur ON samples(file_name, duration_ms);');

  // Try FTS5 trigram first, then unicode61 fallback
  if ExecSQL(
    'CREATE VIRTUAL TABLE IF NOT EXISTS samples_fts USING fts5(' +
    '  file_name, full_path, virtual_path, genre, instrument, catalog_names,' +
    '  tokenize=''trigram''' +
    ');') then
  begin
    FFts5Enabled := True;
    FFts5Trigram := True;
  end
  else if ExecSQL(
    'CREATE VIRTUAL TABLE IF NOT EXISTS samples_fts USING fts5(' +
    '  file_name, full_path, virtual_path, genre, instrument, catalog_names,' +
    '  tokenize=''unicode61''' +
    ');') then
  begin
    FFts5Enabled := True;
    FFts5Trigram := False;
  end
  else
  begin
    FFts5Enabled := False;
    FFts5Trigram := False;
  end;
end;

procedure TSqliteDatabase.TryLoadVec0(const Vec0Path: string);
var
  ErrMsg: PAnsiChar;
  Candidate: string;
  RC: Integer;
begin
  FVec0Loaded := False;
  if not Assigned(sqlite3_enable_load_extension) or not Assigned(sqlite3_load_extension) then
    Exit;

  Candidate := Trim(Vec0Path);
  if (Candidate = '') or not FileExists(Candidate) then
  begin
    {$IFDEF WINDOWS}
    Candidate := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) + 'vec0.dll';
    {$ELSE}
    Candidate := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) + 'vec0.so';
    if not FileExists(Candidate) then
      Candidate := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) + 'libvec0.so';
    {$ENDIF}
    if not FileExists(Candidate) then
      Exit;
  end;

  if sqlite3_enable_load_extension(FDb, 1) <> SQLITE_OK then
    Exit;

  ErrMsg := nil;
  RC := sqlite3_load_extension(FDb, PAnsiChar(Candidate), nil, @ErrMsg);
  if ErrMsg <> nil then
    sqlite3_free(ErrMsg);

  if RC = SQLITE_OK then
  begin
    if ExecSQL(
      'CREATE VIRTUAL TABLE IF NOT EXISTS vec_samples_audio USING vec0(' +
      '  sample_id INTEGER PRIMARY KEY,' +
      '  embedding float[64] distance_metric=cosine' +
      ');' +
      'CREATE VIRTUAL TABLE IF NOT EXISTS vec_samples_text USING vec0(' +
      '  sample_id INTEGER PRIMARY KEY,' +
      '  embedding float[256] distance_metric=cosine' +
      ');') then
      FVec0Loaded := True;
  end;
end;

function TSqliteDatabase.ExecSQL(const SQL: string): Boolean;
var
  ErrMsg: PAnsiChar;
  RC: Integer;
begin
  ErrMsg := nil;
  RC := sqlite3_exec(FDb, PAnsiChar(SQL), nil, nil, @ErrMsg);
  if ErrMsg <> nil then
    sqlite3_free(ErrMsg);
  Result := (RC = SQLITE_OK);
end;

function TSqliteDatabase.Prepare(const SQL: string): PSQLite3Stmt;
var
  RC: Integer;
begin
  Result := nil;
  RC := sqlite3_prepare_v2(FDb, PAnsiChar(SQL), Length(SQL), Result, nil);
  if RC <> SQLITE_OK then
  begin
    if Result <> nil then
    begin
      sqlite3_finalize(Result);
      Result := nil;
    end;
    raise Exception.Create('SQLite prepare error: ' + LastErrorMessage + ' | SQL: ' + SQL);
  end;
end;

function TSqliteDatabase.LastInsertRowId: Int64;
begin
  Result := sqlite3_last_insert_rowid(FDb);
end;

function TSqliteDatabase.LastErrorMessage: string;
var
  P: PAnsiChar;
begin
  if FDb = nil then
  begin
    Result := 'Database not open';
    Exit;
  end;
  P := sqlite3_errmsg(FDb);
  if P = nil then
    Result := ''
  else
    Result := string(P);
end;

procedure TSqliteDatabase.BeginTransaction;
begin
  ExecSQL('BEGIN IMMEDIATE TRANSACTION;');
end;

procedure TSqliteDatabase.Commit;
begin
  ExecSQL('COMMIT;');
end;

procedure TSqliteDatabase.Rollback;
begin
  ExecSQL('ROLLBACK;');
end;

end.
