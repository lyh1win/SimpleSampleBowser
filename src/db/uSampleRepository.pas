unit uSampleRepository;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Math, ZStream, uTypes, uSqlite3Api, uSqliteDatabase,
  uMetadataParser, uVectorEmbedder, uVectorSearch;

type
  TSampleRepository = class
  private
    FDb: TSqliteDatabase;
    procedure SyncFtsRow(SampleId: Int64; const FileName, FullPath, VirtualPath,
      Genre, Instrument, CatalogNames: string);
    function GetCatalogNamesForSample(SampleId: Int64): string;
    function PeaksToBytes(const Peaks: TWaveformPeaks): TBytes;
    function BytesToPeaks(const Data: TBytes): TWaveformPeaks;
    function ReadSampleFromStmt(Stmt: PSQLite3Stmt; IncludePeaks: Boolean): TSampleItem;
    procedure DeleteSamplesByIdsLocked(const Ids: array of Int64);
  public
    constructor Create(ADb: TSqliteDatabase);

    // Folders
    function UpsertFolder(ParentId: Int64; const RootName, FolderName, FullPath,
      VirtualPath, CoverPath: string): Int64;
    function GetFolderTree: TFolderArray;
    function GetRootFolders: TFolderArray;
    function GetRootPathForFolder(FolderId: Int64): string;
    procedure ClearLibrary;

    // Catalogs & rules
    function EnsureCatalog(const Name: string; const CoverPath: string = ''): Int64;
    function ListCatalogs: TCatalogArray;
    function ListCatalogRules: TCatalogRuleArray;
    function AddCatalogRule(const CatalogName, Pattern, MatchTarget: string;
      IsRegex: Boolean; Priority: Integer = 100): Int64;
    procedure DeleteCatalogRule(RuleId: Int64);
    procedure RematchAllCatalogRules;

    // Samples
    function UpsertSample(var Sample: TSampleItem; const Rules: TCatalogRuleArray;
      AutoCatalogFromRoot: Boolean; const RootName: string): Int64;
    function GetSampleQuickMeta(const FullPath: string; out SampleId, FileSize,
      FileMTime: Int64; out CoverPath: string): Boolean;
    procedure UpdateSampleCoverPath(SampleId: Int64; const CoverPath: string);
    function PruneMissingUnderFolder(const FolderVirtualPath: string;
      SeenSamplePaths, SeenFolderPaths: TStringList): Integer;
    procedure RemoveSampleFromLibrary(SampleId: Int64);
    function RemoveFolderFromLibrary(FolderId: Int64;
      const FolderVirtualPath: string): Integer;
    function GetSampleById(SampleId: Int64; IncludePeaks: Boolean = True): TSampleItem;
    function GetSampleWaveformPeaks(SampleId: Int64): TWaveformPeaks;
    function GetSampleCount: Integer;
    procedure UpdateSampleMetadata(SampleId: Int64; const Genre, Instrument,
      MusicalKey: string; BPM: Single; SampleType: TSampleType;
      const Tags: string = '');
    function AddTagToSamples(const SampleIds: array of Int64;
      const TagText: string): Integer;
    procedure CompactDatabase(out BeforeBytes, AfterBytes: Int64);

    // Search & facets
    function SearchSamples(const Filter: TSearchFilter): TSampleArray;
    procedure GetFacetLists(var Facets: TFacetLists);
  end;

implementation

constructor TSampleRepository.Create(ADb: TSqliteDatabase);
begin
  inherited Create;
  FDb := ADb;
end;

const
  ZPEAK_MAGIC: array[0..3] of Byte = (Ord('Z'), Ord('P'), Ord('K'), Ord('1'));

function TSampleRepository.PeaksToBytes(const Peaks: TWaveformPeaks): TBytes;
var
  ByteLen: SizeInt;
  OutMS: TMemoryStream;
  ZS: TCompressionStream;
begin
  ByteLen := Length(Peaks) * SizeOf(TWaveformPeak);
  if ByteLen <= 0 then
  begin
    SetLength(Result, 0);
    Exit;
  end;

  OutMS := TMemoryStream.Create;
  try
    OutMS.WriteBuffer(ZPEAK_MAGIC[0], 4);
    ZS := TCompressionStream.Create(clDefault, OutMS);
    try
      ZS.WriteBuffer(Peaks[0], ByteLen);
    finally
      ZS.Free;
    end;

    // Only keep compressed representation if it actually saves space
    if OutMS.Size < ByteLen then
    begin
      SetLength(Result, OutMS.Size);
      OutMS.Position := 0;
      OutMS.ReadBuffer(Result[0], OutMS.Size);
    end
    else
    begin
      SetLength(Result, ByteLen);
      Move(Peaks[0], Result[0], ByteLen);
    end;
  finally
    OutMS.Free;
  end;
end;

function TSampleRepository.BytesToPeaks(const Data: TBytes): TWaveformPeaks;
var
  Cnt: SizeInt;
  InMS, OutMS: TMemoryStream;
  ZS: TDecompressionStream;
  Buf: array[0..2047] of Byte;
  ReadCnt: LongInt;
begin
  SetLength(Result, 0);
  if Length(Data) = 0 then Exit;

  // Check zlib-compressed waveform magic ('ZPK1')
  if (Length(Data) > 4) and
     (Data[0] = ZPEAK_MAGIC[0]) and (Data[1] = ZPEAK_MAGIC[1]) and
     (Data[2] = ZPEAK_MAGIC[2]) and (Data[3] = ZPEAK_MAGIC[3]) then
  begin
    InMS := TMemoryStream.Create;
    OutMS := TMemoryStream.Create;
    try
      InMS.WriteBuffer(Data[4], Length(Data) - 4);
      InMS.Position := 0;
      try
        ZS := TDecompressionStream.Create(InMS);
        try
          repeat
            ReadCnt := ZS.Read(Buf[0], SizeOf(Buf));
            if ReadCnt > 0 then
              OutMS.WriteBuffer(Buf[0], ReadCnt);
          until ReadCnt <= 0;
        finally
          ZS.Free;
        end;
        Cnt := OutMS.Size div SizeOf(TWaveformPeak);
        SetLength(Result, Cnt);
        if Cnt > 0 then
        begin
          OutMS.Position := 0;
          OutMS.ReadBuffer(Result[0], Cnt * SizeOf(TWaveformPeak));
        end;
      except
        SetLength(Result, 0);
      end;
    finally
      OutMS.Free;
      InMS.Free;
    end;
    Exit;
  end;

  // Legacy uncompressed peaks fallback
  Cnt := Length(Data) div SizeOf(TWaveformPeak);
  SetLength(Result, Cnt);
  if Cnt > 0 then
    Move(Data[0], Result[0], Cnt * SizeOf(TWaveformPeak));
end;

procedure TSampleRepository.SyncFtsRow(SampleId: Int64; const FileName, FullPath,
  VirtualPath, Genre, Instrument, CatalogNames: string);
var
  Stmt: PSQLite3Stmt;
begin
  if not FDb.Fts5Enabled then
    Exit;

  Stmt := FDb.Prepare('DELETE FROM samples_fts WHERE rowid = ?;');
  try
    sqlite3_bind_int64(Stmt, 1, SampleId);
    sqlite3_step(Stmt);
  finally
    sqlite3_finalize(Stmt);
  end;

  Stmt := FDb.Prepare(
    'INSERT INTO samples_fts(rowid, file_name, full_path, virtual_path, genre, instrument, catalog_names) ' +
    'VALUES (?, ?, ?, ?, ?, ?, ?);');
  try
    sqlite3_bind_int64(Stmt, 1, SampleId);
    SqliteBindStr(Stmt, 2, FileName);
    SqliteBindStr(Stmt, 3, FullPath);
    SqliteBindStr(Stmt, 4, VirtualPath);
    SqliteBindStr(Stmt, 5, Genre);
    SqliteBindStr(Stmt, 6, Instrument);
    SqliteBindStr(Stmt, 7, CatalogNames);
    sqlite3_step(Stmt);
  finally
    sqlite3_finalize(Stmt);
  end;
end;

function TSampleRepository.GetCatalogNamesForSample(SampleId: Int64): string;
var
  Stmt: PSQLite3Stmt;
  SL: TStringList;
begin
  Result := '';
  SL := TStringList.Create;
  try
    Stmt := FDb.Prepare(
      'SELECT c.name FROM catalogs c ' +
      'JOIN sample_catalogs sc ON sc.catalog_id = c.id ' +
      'WHERE sc.sample_id = ? ORDER BY c.name;');
    try
      sqlite3_bind_int64(Stmt, 1, SampleId);
      while sqlite3_step(Stmt) = SQLITE_ROW do
        SL.Add(SqliteStmtText(Stmt, 0));
    finally
      sqlite3_finalize(Stmt);
    end;
    Result := SL.CommaText;
  finally
    SL.Free;
  end;
end;

function TSampleRepository.UpsertFolder(ParentId: Int64; const RootName,
  FolderName, FullPath, VirtualPath, CoverPath: string): Int64;
var
  Stmt: PSQLite3Stmt;
begin
  FDb.Lock;
  try
    Stmt := FDb.Prepare('SELECT id, cover_path FROM folders WHERE full_path = ?;');
    try
      SqliteBindStr(Stmt, 1, FullPath);
      if sqlite3_step(Stmt) = SQLITE_ROW then
      begin
        Result := sqlite3_column_int64(Stmt, 0);
        if SqliteStmtText(Stmt, 1) <> CoverPath then
        begin
          sqlite3_finalize(Stmt);
          Stmt := FDb.Prepare('UPDATE folders SET cover_path = ? WHERE id = ?;');
          SqliteBindStr(Stmt, 1, CoverPath);
          sqlite3_bind_int64(Stmt, 2, Result);
          sqlite3_step(Stmt);
        end;
        Exit;
      end;
    finally
      sqlite3_finalize(Stmt);
    end;

    Stmt := FDb.Prepare(
      'INSERT INTO folders(parent_id, root_name, folder_name, full_path, virtual_path, cover_path) ' +
      'VALUES (?, ?, ?, ?, ?, ?);');
    try
      if ParentId > 0 then
        sqlite3_bind_int64(Stmt, 1, ParentId)
      else
        sqlite3_bind_null(Stmt, 1);
      SqliteBindStr(Stmt, 2, RootName);
      SqliteBindStr(Stmt, 3, FolderName);
      SqliteBindStr(Stmt, 4, FullPath);
      SqliteBindStr(Stmt, 5, VirtualPath);
      SqliteBindStr(Stmt, 6, CoverPath);
      sqlite3_step(Stmt);
      Result := FDb.LastInsertRowId;
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    FDb.Unlock;
  end;
end;

function TSampleRepository.GetFolderTree: TFolderArray;
var
  Stmt: PSQLite3Stmt;
  Cnt, Cap: Integer;
begin
  SetLength(Result, 0);
  Cnt := 0;
  Cap := 64;
  SetLength(Result, Cap);

  FDb.Lock;
  try
    Stmt := FDb.Prepare(
      'SELECT f.id, COALESCE(f.parent_id, 0), f.root_name, f.folder_name, ' +
      '       f.full_path, f.virtual_path, f.cover_path, ' +
      '       (SELECT COUNT(*) FROM samples s WHERE s.folder_id = f.id) AS sample_cnt ' +
      'FROM folders f ' +
      'ORDER BY f.virtual_path ASC;');
    try
      while sqlite3_step(Stmt) = SQLITE_ROW do
      begin
        if Cnt >= Cap then
        begin
          Cap := Cap * 2;
          SetLength(Result, Cap);
        end;
        Result[Cnt].Id := sqlite3_column_int64(Stmt, 0);
        Result[Cnt].ParentId := sqlite3_column_int64(Stmt, 1);
        Result[Cnt].RootName := SqliteStmtText(Stmt, 2);
        Result[Cnt].FolderName := SqliteStmtText(Stmt, 3);
        Result[Cnt].FullPath := SqliteStmtText(Stmt, 4);
        Result[Cnt].VirtualPath := SqliteStmtText(Stmt, 5);
        Result[Cnt].CoverPath := SqliteStmtText(Stmt, 6);
        Result[Cnt].SampleCount := sqlite3_column_int(Stmt, 7);
        Inc(Cnt);
      end;
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    FDb.Unlock;
  end;
  SetLength(Result, Cnt);
end;

function TSampleRepository.GetRootFolders: TFolderArray;
var
  Stmt: PSQLite3Stmt;
  Cnt, Cap: Integer;
begin
  SetLength(Result, 0);
  Cnt := 0;
  Cap := 32;
  SetLength(Result, Cap);

  FDb.Lock;
  try
    Stmt := FDb.Prepare(
      'SELECT f.id, COALESCE(f.parent_id, 0), f.root_name, f.folder_name, ' +
      '       f.full_path, f.virtual_path, f.cover_path, 0 ' +
      'FROM folders f ' +
      'WHERE f.parent_id IS NULL OR f.parent_id = 0 ' +
      'ORDER BY f.virtual_path ASC;');
    try
      while sqlite3_step(Stmt) = SQLITE_ROW do
      begin
        if Cnt >= Cap then
        begin
          Cap := Cap * 2;
          SetLength(Result, Cap);
        end;
        Result[Cnt].Id := sqlite3_column_int64(Stmt, 0);
        Result[Cnt].ParentId := sqlite3_column_int64(Stmt, 1);
        Result[Cnt].RootName := SqliteStmtText(Stmt, 2);
        Result[Cnt].FolderName := SqliteStmtText(Stmt, 3);
        Result[Cnt].FullPath := SqliteStmtText(Stmt, 4);
        Result[Cnt].VirtualPath := SqliteStmtText(Stmt, 5);
        Result[Cnt].CoverPath := SqliteStmtText(Stmt, 6);
        Result[Cnt].SampleCount := 0;
        Inc(Cnt);
      end;
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    FDb.Unlock;
  end;
  SetLength(Result, Cnt);
end;

function TSampleRepository.GetRootPathForFolder(FolderId: Int64): string;
var
  Stmt: PSQLite3Stmt;
  CurId, ParentId: Int64;
  Guard: Integer;
begin
  Result := '';
  CurId := FolderId;
  Guard := 0;
  FDb.Lock;
  try
    while (CurId > 0) and (Guard < 64) do
    begin
      Inc(Guard);
      Stmt := FDb.Prepare('SELECT COALESCE(parent_id, 0), full_path FROM folders WHERE id = ?;');
      try
        sqlite3_bind_int64(Stmt, 1, CurId);
        if sqlite3_step(Stmt) = SQLITE_ROW then
        begin
          ParentId := sqlite3_column_int64(Stmt, 0);
          Result := SqliteStmtText(Stmt, 1);
          CurId := ParentId;
        end
        else
          Break;
      finally
        sqlite3_finalize(Stmt);
      end;
    end;
  finally
    FDb.Unlock;
  end;
end;

procedure TSampleRepository.ClearLibrary;
begin
  FDb.Lock;
  try
    FDb.BeginTransaction;
    try
      FDb.ExecSQL('DELETE FROM sample_catalogs;');
      FDb.ExecSQL('DELETE FROM samples;');
      FDb.ExecSQL('DELETE FROM folders;');
      if FDb.Fts5Enabled then
        FDb.ExecSQL('DELETE FROM samples_fts;');
      if FDb.Vec0Loaded then
      begin
        FDb.ExecSQL('DELETE FROM vec_samples_audio;');
        FDb.ExecSQL('DELETE FROM vec_samples_text;');
      end;
      FDb.Commit;
      FDb.ExecSQL('PRAGMA wal_checkpoint(TRUNCATE);');
      FDb.ExecSQL('VACUUM;');
    except
      FDb.Rollback;
      raise;
    end;
  finally
    FDb.Unlock;
  end;
end;

function TSampleRepository.EnsureCatalog(const Name: string; const CoverPath: string): Int64;
var
  Stmt: PSQLite3Stmt;
  CleanName: string;
begin
  CleanName := Trim(Name);
  if CleanName = '' then
  begin
    Result := 0;
    Exit;
  end;

  Stmt := FDb.Prepare('SELECT id FROM catalogs WHERE name = ?;');
  try
    SqliteBindStr(Stmt, 1, CleanName);
    if sqlite3_step(Stmt) = SQLITE_ROW then
    begin
      Result := sqlite3_column_int64(Stmt, 0);
      Exit;
    end;
  finally
    sqlite3_finalize(Stmt);
  end;

  Stmt := FDb.Prepare('INSERT INTO catalogs(name, cover_path) VALUES (?, ?);');
  try
    SqliteBindStr(Stmt, 1, CleanName);
    SqliteBindStr(Stmt, 2, CoverPath);
    sqlite3_step(Stmt);
    Result := FDb.LastInsertRowId;
  finally
    sqlite3_finalize(Stmt);
  end;
end;

function TSampleRepository.ListCatalogs: TCatalogArray;
var
  Stmt: PSQLite3Stmt;
  Cnt, Cap: Integer;
begin
  SetLength(Result, 0);
  Cnt := 0;
  Cap := 32;
  SetLength(Result, Cap);

  FDb.Lock;
  try
    Stmt := FDb.Prepare('SELECT id, name, description, cover_path FROM catalogs ORDER BY name;');
    try
      while sqlite3_step(Stmt) = SQLITE_ROW do
      begin
        if Cnt >= Cap then
        begin
          Cap := Cap * 2;
          SetLength(Result, Cap);
        end;
        Result[Cnt].Id := sqlite3_column_int64(Stmt, 0);
        Result[Cnt].Name := SqliteStmtText(Stmt, 1);
        Result[Cnt].Description := SqliteStmtText(Stmt, 2);
        Result[Cnt].CoverPath := SqliteStmtText(Stmt, 3);
        Inc(Cnt);
      end;
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    FDb.Unlock;
  end;
  SetLength(Result, Cnt);
end;

function TSampleRepository.ListCatalogRules: TCatalogRuleArray;
var
  Stmt: PSQLite3Stmt;
  Cnt, Cap: Integer;
begin
  SetLength(Result, 0);
  Cnt := 0;
  Cap := 32;
  SetLength(Result, Cap);

  FDb.Lock;
  try
    Stmt := FDb.Prepare(
      'SELECT r.id, r.catalog_id, c.name, r.pattern, r.match_target, r.is_regex, r.priority ' +
      'FROM catalog_rules r JOIN catalogs c ON c.id = r.catalog_id ' +
      'ORDER BY r.priority ASC, r.id ASC;');
    try
      while sqlite3_step(Stmt) = SQLITE_ROW do
      begin
        if Cnt >= Cap then
        begin
          Cap := Cap * 2;
          SetLength(Result, Cap);
        end;
        Result[Cnt].Id := sqlite3_column_int64(Stmt, 0);
        Result[Cnt].CatalogId := sqlite3_column_int64(Stmt, 1);
        Result[Cnt].CatalogName := SqliteStmtText(Stmt, 2);
        Result[Cnt].Pattern := SqliteStmtText(Stmt, 3);
        Result[Cnt].MatchTarget := SqliteStmtText(Stmt, 4);
        Result[Cnt].IsRegex := sqlite3_column_int(Stmt, 5) <> 0;
        Result[Cnt].Priority := sqlite3_column_int(Stmt, 6);
        Inc(Cnt);
      end;
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    FDb.Unlock;
  end;
  SetLength(Result, Cnt);
end;

function TSampleRepository.AddCatalogRule(const CatalogName, Pattern, MatchTarget: string;
  IsRegex: Boolean; Priority: Integer): Int64;
var
  CatId: Int64;
  Stmt: PSQLite3Stmt;
begin
  FDb.Lock;
  try
    CatId := EnsureCatalog(CatalogName);
    Stmt := FDb.Prepare(
      'INSERT INTO catalog_rules(catalog_id, pattern, match_target, is_regex, priority) ' +
      'VALUES (?, ?, ?, ?, ?);');
    try
      sqlite3_bind_int64(Stmt, 1, CatId);
      SqliteBindStr(Stmt, 2, Pattern);
      SqliteBindStr(Stmt, 3, MatchTarget);
      if IsRegex then sqlite3_bind_int(Stmt, 4, 1) else sqlite3_bind_int(Stmt, 4, 0);
      sqlite3_bind_int(Stmt, 5, Priority);
      sqlite3_step(Stmt);
      Result := FDb.LastInsertRowId;
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    FDb.Unlock;
  end;
end;

procedure TSampleRepository.DeleteCatalogRule(RuleId: Int64);
var
  Stmt: PSQLite3Stmt;
begin
  FDb.Lock;
  try
    Stmt := FDb.Prepare('DELETE FROM catalog_rules WHERE id = ?;');
    try
      sqlite3_bind_int64(Stmt, 1, RuleId);
      sqlite3_step(Stmt);
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    FDb.Unlock;
  end;
end;

procedure TSampleRepository.RematchAllCatalogRules;
var
  Rules: TCatalogRuleArray;
  Stmt, LinkStmt: PSQLite3Stmt;
  SId: Int64;
  FName, FPath: string;
  I: Integer;
begin
  Rules := ListCatalogRules;
  FDb.Lock;
  try
    FDb.BeginTransaction;
    try
      FDb.ExecSQL('DELETE FROM sample_catalogs WHERE matched_by = ''rule'';');
      Stmt := FDb.Prepare('SELECT id, file_name, full_path FROM samples;');
      try
        LinkStmt := FDb.Prepare(
          'INSERT OR IGNORE INTO sample_catalogs(sample_id, catalog_id, matched_by) VALUES (?, ?, ''rule'');');
        try
          while sqlite3_step(Stmt) = SQLITE_ROW do
          begin
            SId := sqlite3_column_int64(Stmt, 0);
            FName := SqliteStmtText(Stmt, 1);
            FPath := SqliteStmtText(Stmt, 2);
            for I := 0 to High(Rules) do
            begin
              if MatchesCatalogRule(Rules[I], FPath, FName) then
              begin
                sqlite3_reset(LinkStmt);
                sqlite3_bind_int64(LinkStmt, 1, SId);
                sqlite3_bind_int64(LinkStmt, 2, Rules[I].CatalogId);
                sqlite3_step(LinkStmt);
              end;
            end;
          end;
        finally
          sqlite3_finalize(LinkStmt);
        end;
      finally
        sqlite3_finalize(Stmt);
      end;
      FDb.Commit;
    except
      FDb.Rollback;
      raise;
    end;
  finally
    FDb.Unlock;
  end;
end;

function TSampleRepository.UpsertSample(var Sample: TSampleItem;
  const Rules: TCatalogRuleArray; AutoCatalogFromRoot: Boolean;
  const RootName: string): Int64;
var
  Stmt, LinkStmt: PSQLite3Stmt;
  ExistingId, CatId: Int64;
  PeaksBytes, TextVecBytes, AudioVecBytes: TBytes;
  I: Integer;
begin
  FDb.Lock;
  try
    ExistingId := 0;
    Stmt := FDb.Prepare('SELECT id FROM samples WHERE full_path = ?;');
    try
      SqliteBindStr(Stmt, 1, Sample.FullPath);
      if sqlite3_step(Stmt) = SQLITE_ROW then
        ExistingId := sqlite3_column_int64(Stmt, 0);
    finally
      sqlite3_finalize(Stmt);
    end;

    PeaksBytes := PeaksToBytes(Sample.WaveformPeaks);
    if Length(Sample.TextEmbedding) = 0 then
      Sample.TextEmbedding := BuildTextEmbedding(
        Sample.FullPath, Sample.FileName, Sample.Genre, Sample.Instrument,
        Sample.MusicalKey, SampleTypeToStr(Sample.SampleType), Sample.CatalogNames,
        Sample.Tags);
    TextVecBytes := VectorToQuantizedBytes(Sample.TextEmbedding);
    AudioVecBytes := VectorToQuantizedBytes(Sample.AudioEmbedding);

    if ExistingId > 0 then
    begin
      Stmt := FDb.Prepare(
        'UPDATE samples SET folder_id=?, file_name=?, virtual_path=?, file_ext=?, ' +
        'file_size=?, file_mtime=?, file_hash=?, duration_ms=?, sample_rate=?, channels=?, bit_depth=?, ' +
        'genre=?, instrument=?, musical_key=?, bpm=?, sample_type=?, cover_path=?, ' +
        'waveform_peaks=?, text_embedding=?, audio_embedding=?, updated_at=datetime(''now'') ' +
        'WHERE id=?;');
      try
        sqlite3_bind_int64(Stmt, 1, Sample.FolderId);
        SqliteBindStr(Stmt, 2, Sample.FileName);
        SqliteBindStr(Stmt, 3, Sample.VirtualPath);
        SqliteBindStr(Stmt, 4, Sample.FileExt);
        sqlite3_bind_int64(Stmt, 5, Sample.FileSize);
        sqlite3_bind_int64(Stmt, 6, Sample.FileMTime);
        SqliteBindStr(Stmt, 7, Sample.FileHash);
        sqlite3_bind_int(Stmt, 8, Sample.DurationMs);
        sqlite3_bind_int(Stmt, 9, Sample.SampleRate);
        sqlite3_bind_int(Stmt, 10, Sample.Channels);
        sqlite3_bind_int(Stmt, 11, Sample.BitDepth);
        SqliteBindStr(Stmt, 12, Sample.Genre);
        SqliteBindStr(Stmt, 13, Sample.Instrument);
        SqliteBindStr(Stmt, 14, Sample.MusicalKey);
        sqlite3_bind_double(Stmt, 15, Sample.BPM);
        SqliteBindStr(Stmt, 16, SampleTypeToStr(Sample.SampleType));
        SqliteBindStr(Stmt, 17, Sample.CoverPath);
        SqliteBindBytes(Stmt, 18, PeaksBytes);
        SqliteBindBytes(Stmt, 19, TextVecBytes);
        SqliteBindBytes(Stmt, 20, AudioVecBytes);
        sqlite3_bind_int64(Stmt, 21, ExistingId);
        sqlite3_step(Stmt);
      finally
        sqlite3_finalize(Stmt);
      end;
      Sample.Id := ExistingId;
    end
    else
    begin
      Stmt := FDb.Prepare(
        'INSERT INTO samples(folder_id, file_name, full_path, virtual_path, file_ext, ' +
        'file_size, file_mtime, file_hash, duration_ms, sample_rate, channels, bit_depth, ' +
        'genre, instrument, musical_key, bpm, sample_type, tags, cover_path, ' +
        'waveform_peaks, text_embedding, audio_embedding) ' +
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);');
      try
        sqlite3_bind_int64(Stmt, 1, Sample.FolderId);
        SqliteBindStr(Stmt, 2, Sample.FileName);
        SqliteBindStr(Stmt, 3, Sample.FullPath);
        SqliteBindStr(Stmt, 4, Sample.VirtualPath);
        SqliteBindStr(Stmt, 5, Sample.FileExt);
        sqlite3_bind_int64(Stmt, 6, Sample.FileSize);
        sqlite3_bind_int64(Stmt, 7, Sample.FileMTime);
        SqliteBindStr(Stmt, 8, Sample.FileHash);
        sqlite3_bind_int(Stmt, 9, Sample.DurationMs);
        sqlite3_bind_int(Stmt, 10, Sample.SampleRate);
        sqlite3_bind_int(Stmt, 11, Sample.Channels);
        sqlite3_bind_int(Stmt, 12, Sample.BitDepth);
        SqliteBindStr(Stmt, 13, Sample.Genre);
        SqliteBindStr(Stmt, 14, Sample.Instrument);
        SqliteBindStr(Stmt, 15, Sample.MusicalKey);
        sqlite3_bind_double(Stmt, 16, Sample.BPM);
        SqliteBindStr(Stmt, 17, SampleTypeToStr(Sample.SampleType));
        SqliteBindStr(Stmt, 18, Sample.Tags);
        SqliteBindStr(Stmt, 19, Sample.CoverPath);
        SqliteBindBytes(Stmt, 20, PeaksBytes);
        SqliteBindBytes(Stmt, 21, TextVecBytes);
        SqliteBindBytes(Stmt, 22, AudioVecBytes);
        sqlite3_step(Stmt);
        Sample.Id := FDb.LastInsertRowId;
      finally
        sqlite3_finalize(Stmt);
      end;
    end;

    // Auto-assign catalogs by root folder name & path/filename rules
    LinkStmt := FDb.Prepare(
      'INSERT OR IGNORE INTO sample_catalogs(sample_id, catalog_id, matched_by) VALUES (?, ?, ?);');
    try
      if AutoCatalogFromRoot and (Trim(RootName) <> '') then
      begin
        CatId := EnsureCatalog(RootName, Sample.CoverPath);
        if CatId > 0 then
        begin
          sqlite3_reset(LinkStmt);
          sqlite3_bind_int64(LinkStmt, 1, Sample.Id);
          sqlite3_bind_int64(LinkStmt, 2, CatId);
          SqliteBindStr(LinkStmt, 3, 'folder');
          sqlite3_step(LinkStmt);
        end;
      end;

      for I := 0 to High(Rules) do
      begin
        if MatchesCatalogRule(Rules[I], Sample.FullPath, Sample.FileName) then
        begin
          sqlite3_reset(LinkStmt);
          sqlite3_bind_int64(LinkStmt, 1, Sample.Id);
          sqlite3_bind_int64(LinkStmt, 2, Rules[I].CatalogId);
          SqliteBindStr(LinkStmt, 3, 'rule');
          sqlite3_step(LinkStmt);
        end;
      end;
    finally
      sqlite3_finalize(LinkStmt);
    end;

    Sample.CatalogNames := GetCatalogNamesForSample(Sample.Id);
    SyncFtsRow(Sample.Id, Sample.FileName, Sample.FullPath, Sample.VirtualPath,
      Sample.Genre, Sample.Instrument, Trim(Sample.CatalogNames + ' ' + Sample.Tags));
    UpsertSampleVectors(FDb, Sample.Id, Sample.TextEmbedding, Sample.AudioEmbedding);
    Result := Sample.Id;
  finally
    FDb.Unlock;
  end;
end;

function TSampleRepository.GetSampleQuickMeta(const FullPath: string;
  out SampleId, FileSize, FileMTime: Int64; out CoverPath: string): Boolean;
var
  Stmt: PSQLite3Stmt;
begin
  Result := False;
  SampleId := 0;
  FileSize := 0;
  FileMTime := 0;
  CoverPath := '';
  FDb.Lock;
  try
    Stmt := FDb.Prepare('SELECT id, file_size, file_mtime, cover_path FROM samples WHERE full_path = ?;');
    try
      SqliteBindStr(Stmt, 1, FullPath);
      if sqlite3_step(Stmt) = SQLITE_ROW then
      begin
        SampleId := sqlite3_column_int64(Stmt, 0);
        FileSize := sqlite3_column_int64(Stmt, 1);
        FileMTime := sqlite3_column_int64(Stmt, 2);
        CoverPath := SqliteStmtText(Stmt, 3);
        Result := True;
      end;
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    FDb.Unlock;
  end;
end;

procedure TSampleRepository.UpdateSampleCoverPath(SampleId: Int64;
  const CoverPath: string);
var
  Stmt: PSQLite3Stmt;
begin
  FDb.Lock;
  try
    Stmt := FDb.Prepare('UPDATE samples SET cover_path = ?, updated_at = datetime(''now'') WHERE id = ?;');
    try
      SqliteBindStr(Stmt, 1, CoverPath);
      sqlite3_bind_int64(Stmt, 2, SampleId);
      sqlite3_step(Stmt);
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    FDb.Unlock;
  end;
end;

procedure TSampleRepository.DeleteSamplesByIdsLocked(const Ids: array of Int64);
var
  DelStmt, DelFts, DelVecA, DelVecT: PSQLite3Stmt;
  I: Integer;
begin
  if Length(Ids) = 0 then Exit;

  DelStmt := FDb.Prepare('DELETE FROM samples WHERE id = ?;');
  DelFts := nil;
  DelVecA := nil;
  DelVecT := nil;
  if FDb.Fts5Enabled then
    DelFts := FDb.Prepare('DELETE FROM samples_fts WHERE rowid = ?;');
  if FDb.Vec0Loaded then
  begin
    DelVecA := FDb.Prepare('DELETE FROM vec_samples_audio WHERE sample_id = ?;');
    DelVecT := FDb.Prepare('DELETE FROM vec_samples_text WHERE sample_id = ?;');
  end;
  try
    for I := 0 to High(Ids) do
    begin
      sqlite3_reset(DelStmt);
      sqlite3_bind_int64(DelStmt, 1, Ids[I]);
      sqlite3_step(DelStmt);

      if DelFts <> nil then
      begin
        sqlite3_reset(DelFts);
        sqlite3_bind_int64(DelFts, 1, Ids[I]);
        sqlite3_step(DelFts);
      end;
      if DelVecA <> nil then
      begin
        sqlite3_reset(DelVecA);
        sqlite3_bind_int64(DelVecA, 1, Ids[I]);
        sqlite3_step(DelVecA);
      end;
      if DelVecT <> nil then
      begin
        sqlite3_reset(DelVecT);
        sqlite3_bind_int64(DelVecT, 1, Ids[I]);
        sqlite3_step(DelVecT);
      end;
    end;
  finally
    sqlite3_finalize(DelStmt);
    if DelFts <> nil then sqlite3_finalize(DelFts);
    if DelVecA <> nil then sqlite3_finalize(DelVecA);
    if DelVecT <> nil then sqlite3_finalize(DelVecT);
  end;
end;

function TSampleRepository.PruneMissingUnderFolder(const FolderVirtualPath: string;
  SeenSamplePaths, SeenFolderPaths: TStringList): Integer;
var
  Stmt, DelStmt: PSQLite3Stmt;
  IdsToDelete: array of Int64;
  FolderIdsToDelete: array of Int64;
  Cnt, Cap, I: Integer;
  ItemId: Int64;
  ItemPath: string;
begin
  Result := 0;
  if Trim(FolderVirtualPath) = '' then Exit;

  FDb.Lock;
  try
    // 1. Find samples under FolderVirtualPath that were not seen on disk
    Cnt := 0;
    Cap := 64;
    SetLength(IdsToDelete, Cap);
    Stmt := FDb.Prepare(
      'SELECT id, full_path FROM samples WHERE virtual_path LIKE ?;');
    try
      SqliteBindStr(Stmt, 1, FolderVirtualPath + '/%');
      while sqlite3_step(Stmt) = SQLITE_ROW do
      begin
        ItemId := sqlite3_column_int64(Stmt, 0);
        ItemPath := SqliteStmtText(Stmt, 1);
        if (SeenSamplePaths = nil) or (SeenSamplePaths.IndexOf(ItemPath) < 0) then
        begin
          if Cnt >= Cap then
          begin
            Cap := Cap * 2;
            SetLength(IdsToDelete, Cap);
          end;
          IdsToDelete[Cnt] := ItemId;
          Inc(Cnt);
        end;
      end;
    finally
      sqlite3_finalize(Stmt);
    end;
    SetLength(IdsToDelete, Cnt);

    if Cnt > 0 then
    begin
      DeleteSamplesByIdsLocked(IdsToDelete);
      Result := Cnt;
    end;

    // 2. Remove subfolders under FolderVirtualPath that no longer exist on disk
    Cnt := 0;
    Cap := 32;
    SetLength(FolderIdsToDelete, Cap);
    Stmt := FDb.Prepare(
      'SELECT id, full_path FROM folders WHERE virtual_path = ? OR virtual_path LIKE ?;');
    try
      SqliteBindStr(Stmt, 1, FolderVirtualPath);
      SqliteBindStr(Stmt, 2, FolderVirtualPath + '/%');
      while sqlite3_step(Stmt) = SQLITE_ROW do
      begin
        ItemId := sqlite3_column_int64(Stmt, 0);
        ItemPath := SqliteStmtText(Stmt, 1);
        if (SeenFolderPaths = nil) or (SeenFolderPaths.IndexOf(ItemPath) < 0) then
        begin
          if Cnt >= Cap then
          begin
            Cap := Cap * 2;
            SetLength(FolderIdsToDelete, Cap);
          end;
          FolderIdsToDelete[Cnt] := ItemId;
          Inc(Cnt);
        end;
      end;
    finally
      sqlite3_finalize(Stmt);
    end;

    if Cnt > 0 then
    begin
      DelStmt := FDb.Prepare('DELETE FROM folders WHERE id = ?;');
      try
        for I := 0 to Cnt - 1 do
        begin
          sqlite3_reset(DelStmt);
          sqlite3_bind_int64(DelStmt, 1, FolderIdsToDelete[I]);
          sqlite3_step(DelStmt);
        end;
      finally
        sqlite3_finalize(DelStmt);
      end;
    end;
  finally
    FDb.Unlock;
  end;
end;

procedure TSampleRepository.RemoveSampleFromLibrary(SampleId: Int64);
var
  Ids: array[0..0] of Int64;
begin
  if SampleId <= 0 then Exit;
  Ids[0] := SampleId;
  FDb.Lock;
  try
    FDb.BeginTransaction;
    try
      DeleteSamplesByIdsLocked(Ids);
      FDb.Commit;
    except
      FDb.Rollback;
      raise;
    end;
  finally
    FDb.Unlock;
  end;
end;

function TSampleRepository.RemoveFolderFromLibrary(FolderId: Int64;
  const FolderVirtualPath: string): Integer;
var
  Stmt: PSQLite3Stmt;
  Ids: array of Int64;
  Cnt, Cap: Integer;
begin
  Result := 0;
  if FolderId <= 0 then Exit;

  FDb.Lock;
  try
    FDb.BeginTransaction;
    try
      Cnt := 0;
      Cap := 64;
      SetLength(Ids, Cap);
      Stmt := FDb.Prepare(
        'SELECT id FROM samples WHERE folder_id = ? OR virtual_path LIKE ?;');
      try
        sqlite3_bind_int64(Stmt, 1, FolderId);
        SqliteBindStr(Stmt, 2, FolderVirtualPath + '/%');
        while sqlite3_step(Stmt) = SQLITE_ROW do
        begin
          if Cnt >= Cap then
          begin
            Cap := Cap * 2;
            SetLength(Ids, Cap);
          end;
          Ids[Cnt] := sqlite3_column_int64(Stmt, 0);
          Inc(Cnt);
        end;
      finally
        sqlite3_finalize(Stmt);
      end;
      SetLength(Ids, Cnt);

      if Cnt > 0 then
      begin
        DeleteSamplesByIdsLocked(Ids);
        Result := Cnt;
      end;

      Stmt := FDb.Prepare('DELETE FROM folders WHERE id = ?;');
      try
        sqlite3_bind_int64(Stmt, 1, FolderId);
        sqlite3_step(Stmt);
      finally
        sqlite3_finalize(Stmt);
      end;

      FDb.Commit;
      FDb.ExecSQL('PRAGMA wal_checkpoint(TRUNCATE);');
      FDb.ExecSQL('VACUUM;');
    except
      FDb.Rollback;
      raise;
    end;
  finally
    FDb.Unlock;
  end;
end;

function TSampleRepository.ReadSampleFromStmt(Stmt: PSQLite3Stmt;
  IncludePeaks: Boolean): TSampleItem;
begin
  FillChar(Result, SizeOf(Result), 0);
  Result.Id := sqlite3_column_int64(Stmt, 0);
  Result.FolderId := sqlite3_column_int64(Stmt, 1);
  Result.FileName := SqliteStmtText(Stmt, 2);
  Result.FullPath := SqliteStmtText(Stmt, 3);
  Result.VirtualPath := SqliteStmtText(Stmt, 4);
  Result.FileExt := SqliteStmtText(Stmt, 5);
  Result.FileSize := sqlite3_column_int64(Stmt, 6);
  Result.FileMTime := sqlite3_column_int64(Stmt, 7);
  Result.DurationMs := sqlite3_column_int(Stmt, 8);
  Result.SampleRate := sqlite3_column_int(Stmt, 9);
  Result.Channels := sqlite3_column_int(Stmt, 10);
  Result.BitDepth := sqlite3_column_int(Stmt, 11);
  Result.Genre := SqliteStmtText(Stmt, 12);
  Result.Instrument := SqliteStmtText(Stmt, 13);
  Result.MusicalKey := SqliteStmtText(Stmt, 14);
  Result.BPM := Single(sqlite3_column_double(Stmt, 15));
  Result.SampleType := StrToSampleType(SqliteStmtText(Stmt, 16));
  Result.CoverPath := SqliteStmtText(Stmt, 17);
  Result.CatalogNames := SqliteStmtText(Stmt, 18);
  if IncludePeaks then
    Result.WaveformPeaks := BytesToPeaks(SqliteStmtBlob(Stmt, 19));
  if sqlite3_column_count(Stmt) > 20 then
    Result.FileHash := SqliteStmtText(Stmt, 20);
  if sqlite3_column_count(Stmt) > 21 then
    Result.Tags := SqliteStmtText(Stmt, 21);
end;

function TSampleRepository.GetSampleById(SampleId: Int64;
  IncludePeaks: Boolean): TSampleItem;
var
  Stmt: PSQLite3Stmt;
begin
  FillChar(Result, SizeOf(Result), 0);
  FDb.Lock;
  try
    Stmt := FDb.Prepare(
      'SELECT s.id, s.folder_id, s.file_name, s.full_path, s.virtual_path, s.file_ext, ' +
      '       s.file_size, s.file_mtime, s.duration_ms, s.sample_rate, s.channels, s.bit_depth, ' +
      '       s.genre, s.instrument, s.musical_key, s.bpm, s.sample_type, s.cover_path, ' +
      '       COALESCE((SELECT GROUP_CONCAT(c.name, '', '') FROM catalogs c ' +
      '                 JOIN sample_catalogs sc ON sc.catalog_id = c.id WHERE sc.sample_id = s.id), ''''), ' +
      '       s.waveform_peaks, s.file_hash, s.tags ' +
      'FROM samples s WHERE s.id = ?;');
    try
      sqlite3_bind_int64(Stmt, 1, SampleId);
      if sqlite3_step(Stmt) = SQLITE_ROW then
        Result := ReadSampleFromStmt(Stmt, IncludePeaks);
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    FDb.Unlock;
  end;
end;

function TSampleRepository.GetSampleWaveformPeaks(SampleId: Int64): TWaveformPeaks;
var
  Stmt: PSQLite3Stmt;
begin
  SetLength(Result, 0);
  FDb.Lock;
  try
    Stmt := FDb.Prepare('SELECT waveform_peaks FROM samples WHERE id = ?;');
    try
      sqlite3_bind_int64(Stmt, 1, SampleId);
      if sqlite3_step(Stmt) = SQLITE_ROW then
        Result := BytesToPeaks(SqliteStmtBlob(Stmt, 0));
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    FDb.Unlock;
  end;
end;

function TSampleRepository.GetSampleCount: Integer;
var
  Stmt: PSQLite3Stmt;
begin
  Result := 0;
  FDb.Lock;
  try
    Stmt := FDb.Prepare('SELECT COUNT(*) FROM samples;');
    try
      if sqlite3_step(Stmt) = SQLITE_ROW then
        Result := sqlite3_column_int(Stmt, 0);
    finally
      sqlite3_finalize(Stmt);
    end;
  finally
    FDb.Unlock;
  end;
end;

procedure TSampleRepository.UpdateSampleMetadata(SampleId: Int64;
  const Genre, Instrument, MusicalKey: string; BPM: Single;
  SampleType: TSampleType; const Tags: string);
var
  Sample: TSampleItem;
  TextVecBytes: TBytes;
  Stmt: PSQLite3Stmt;
begin
  Sample := GetSampleById(SampleId, False);
  if Sample.Id = 0 then Exit;

  Sample.Genre := Trim(Genre);
  Sample.Instrument := Trim(Instrument);
  Sample.MusicalKey := Trim(MusicalKey);
  Sample.BPM := BPM;
  Sample.SampleType := SampleType;
  if Tags <> '' then
    Sample.Tags := Trim(Tags)
  else if Tags = '' then
    Sample.Tags := Trim(Tags);
  Sample.TextEmbedding := BuildTextEmbedding(
    Sample.FullPath, Sample.FileName, Sample.Genre, Sample.Instrument,
    Sample.MusicalKey, SampleTypeToStr(Sample.SampleType), Sample.CatalogNames,
    Sample.Tags);
  TextVecBytes := VectorToQuantizedBytes(Sample.TextEmbedding);

  FDb.Lock;
  try
    Stmt := FDb.Prepare(
      'UPDATE samples SET genre=?, instrument=?, musical_key=?, bpm=?, sample_type=?, ' +
      'tags=?, text_embedding=?, updated_at=datetime(''now'') WHERE id=?;');
    try
      SqliteBindStr(Stmt, 1, Sample.Genre);
      SqliteBindStr(Stmt, 2, Sample.Instrument);
      SqliteBindStr(Stmt, 3, Sample.MusicalKey);
      sqlite3_bind_double(Stmt, 4, Sample.BPM);
      SqliteBindStr(Stmt, 5, SampleTypeToStr(Sample.SampleType));
      SqliteBindStr(Stmt, 6, Sample.Tags);
      SqliteBindBytes(Stmt, 7, TextVecBytes);
      sqlite3_bind_int64(Stmt, 8, SampleId);
      sqlite3_step(Stmt);
    finally
      sqlite3_finalize(Stmt);
    end;

    SyncFtsRow(Sample.Id, Sample.FileName, Sample.FullPath, Sample.VirtualPath,
      Sample.Genre, Sample.Instrument, Trim(Sample.CatalogNames + ' ' + Sample.Tags));
    UpsertSampleVectors(FDb, Sample.Id, Sample.TextEmbedding, Sample.AudioEmbedding);
  finally
    FDb.Unlock;
  end;
end;

function MergeTagLists(const ExistingTags, NewTags: string): string;
var
  SL, NewSL: TStringList;
  I, J: Integer;
  T: string;
  Exists: Boolean;
begin
  SL := TStringList.Create;
  NewSL := TStringList.Create;
  try
    SL.Delimiter := ',';
    SL.StrictDelimiter := True;
    SL.DelimitedText := ExistingTags;
    for I := SL.Count - 1 downto 0 do
    begin
      SL[I] := Trim(SL[I]);
      if SL[I] = '' then SL.Delete(I);
    end;

    NewSL.Delimiter := ',';
    NewSL.StrictDelimiter := True;
    NewSL.DelimitedText := NewTags;
    for I := 0 to NewSL.Count - 1 do
    begin
      T := Trim(NewSL[I]);
      if T = '' then Continue;
      Exists := False;
      for J := 0 to SL.Count - 1 do
        if SameText(SL[J], T) then
        begin
          Exists := True;
          Break;
        end;
      if not Exists then
        SL.Add(T);
    end;

    Result := '';
    for I := 0 to SL.Count - 1 do
    begin
      if I > 0 then Result := Result + ', ';
      Result := Result + SL[I];
    end;
  finally
    NewSL.Free;
    SL.Free;
  end;
end;

function TSampleRepository.AddTagToSamples(const SampleIds: array of Int64;
  const TagText: string): Integer;
var
  I: Integer;
  Sample: TSampleItem;
  Merged: string;
  TextVec: TFloatVector;
  TextVecBytes: TBytes;
  UpdStmt: PSQLite3Stmt;
begin
  Result := 0;
  if (Length(SampleIds) = 0) or (Trim(TagText) = '') then Exit;

  FDb.Lock;
  try
    FDb.BeginTransaction;
    try
      UpdStmt := FDb.Prepare(
        'UPDATE samples SET tags=?, text_embedding=?, updated_at=datetime(''now'') WHERE id=?;');
      try
        for I := 0 to High(SampleIds) do
        begin
          // Read sample row inside lock without re-locking via direct query
          Sample.Id := SampleIds[I];
          FDb.Unlock;
          try
            Sample := GetSampleById(SampleIds[I], False);
          finally
            FDb.Lock;
          end;
          if Sample.Id = 0 then Continue;

          Merged := MergeTagLists(Sample.Tags, TagText);
          if Merged = Sample.Tags then Continue;

          TextVec := BuildTextEmbedding(Sample.FullPath, Sample.FileName,
            Sample.Genre, Sample.Instrument, Sample.MusicalKey,
            SampleTypeToStr(Sample.SampleType), Sample.CatalogNames, Merged);
          TextVecBytes := VectorToQuantizedBytes(TextVec);

          sqlite3_reset(UpdStmt);
          SqliteBindStr(UpdStmt, 1, Merged);
          SqliteBindBytes(UpdStmt, 2, TextVecBytes);
          sqlite3_bind_int64(UpdStmt, 3, Sample.Id);
          sqlite3_step(UpdStmt);

          SyncFtsRow(Sample.Id, Sample.FileName, Sample.FullPath, Sample.VirtualPath,
            Sample.Genre, Sample.Instrument, Trim(Sample.CatalogNames + ' ' + Merged));
          UpsertSampleVectors(FDb, Sample.Id, TextVec, Sample.AudioEmbedding);
          Inc(Result);
        end;
      finally
        sqlite3_finalize(UpdStmt);
      end;
      FDb.Commit;
    except
      FDb.Rollback;
      raise;
    end;
  finally
    FDb.Unlock;
  end;
end;

function GetDbFileSizeBytes(const DbPath: string): Int64;
var
  SR: TSearchRec;
begin
  Result := 0;
  if FindFirst(DbPath, faAnyFile, SR) = 0 then
  begin
    Result := SR.Size;
    FindClose(SR);
  end;
  if FindFirst(DbPath + '-wal', faAnyFile, SR) = 0 then
  begin
    Result := Result + SR.Size;
    FindClose(SR);
  end;
end;

procedure TSampleRepository.CompactDatabase(out BeforeBytes, AfterBytes: Int64);
var
  SelStmt, UpdStmt: PSQLite3Stmt;
  SId: Int64;
  RawPeaks, RawText, RawAudio: TBytes;
  NewPeaks, NewText, NewAudio: TBytes;
  Peaks: TWaveformPeaks;
  Vec: TFloatVector;
  NeedsUpdate: Boolean;
begin
  BeforeBytes := GetDbFileSizeBytes(FDb.DbPath);
  AfterBytes := BeforeBytes;

  FDb.Lock;
  try
    // 1. Re-compress legacy waveform peaks with zlib ('ZPK1') and quantize legacy Float32 vectors to Int8
    FDb.BeginTransaction;
    try
      SelStmt := FDb.Prepare('SELECT id, waveform_peaks, text_embedding, audio_embedding FROM samples;');
      UpdStmt := FDb.Prepare(
        'UPDATE samples SET waveform_peaks=?, text_embedding=?, audio_embedding=? WHERE id=?;');
      try
        while sqlite3_step(SelStmt) = SQLITE_ROW do
        begin
          SId := sqlite3_column_int64(SelStmt, 0);
          RawPeaks := SqliteStmtBlob(SelStmt, 1);
          RawText := SqliteStmtBlob(SelStmt, 2);
          RawAudio := SqliteStmtBlob(SelStmt, 3);
          NewPeaks := RawPeaks;
          NewText := RawText;
          NewAudio := RawAudio;
          NeedsUpdate := False;

          if (Length(RawPeaks) > 4) and
             not ((RawPeaks[0] = ZPEAK_MAGIC[0]) and (RawPeaks[1] = ZPEAK_MAGIC[1]) and
                  (RawPeaks[2] = ZPEAK_MAGIC[2]) and (RawPeaks[3] = ZPEAK_MAGIC[3])) then
          begin
            Peaks := BytesToPeaks(RawPeaks);
            NewPeaks := PeaksToBytes(Peaks);
            if Length(NewPeaks) < Length(RawPeaks) then
              NeedsUpdate := True
            else
              NewPeaks := RawPeaks;
          end;

          if Length(RawText) > TEXT_EMBEDDING_DIM then
          begin
            Vec := BytesToVector(RawText, TEXT_EMBEDDING_DIM);
            NewText := VectorToQuantizedBytes(Vec);
            NeedsUpdate := True;
          end;

          if Length(RawAudio) > AUDIO_EMBEDDING_DIM then
          begin
            Vec := BytesToVector(RawAudio, AUDIO_EMBEDDING_DIM);
            NewAudio := VectorToQuantizedBytes(Vec);
            NeedsUpdate := True;
          end;

          if NeedsUpdate then
          begin
            sqlite3_reset(UpdStmt);
            SqliteBindBytes(UpdStmt, 1, NewPeaks);
            SqliteBindBytes(UpdStmt, 2, NewText);
            SqliteBindBytes(UpdStmt, 3, NewAudio);
            sqlite3_bind_int64(UpdStmt, 4, SId);
            sqlite3_step(UpdStmt);
          end;
        end;
      finally
        sqlite3_finalize(UpdStmt);
        sqlite3_finalize(SelStmt);
      end;
      FDb.Commit;
    except
      FDb.Rollback;
      raise;
    end;

    // 2. Optimize FTS5 segments, truncate WAL, and VACUUM database
    if FDb.Fts5Enabled then
      FDb.ExecSQL('INSERT INTO samples_fts(samples_fts) VALUES(''optimize'');');
    FDb.ExecSQL('PRAGMA wal_checkpoint(TRUNCATE);');
    FDb.ExecSQL('VACUUM;');
    FDb.ExecSQL('PRAGMA wal_checkpoint(TRUNCATE);');
  finally
    FDb.Unlock;
  end;

  AfterBytes := GetDbFileSizeBytes(FDb.DbPath);
end;

function TSampleRepository.SearchSamples(const Filter: TSearchFilter): TSampleArray;
var
  SQL, WhereClause, FolderVPath: string;
  Stmt: PSQLite3Stmt;
  BindTexts: array of string;
  BindTypes: array of Integer; // 0=text, 1=int64, 2=double
  BindInts: array of Int64;
  BindFloats: array of Double;
  BindCount: Integer;
  Cnt, Cap, I: Integer;
  VecQuery: TFloatVector;
  VecMatches: TVectorMatchArray;
  SimMap: array of TVectorMatch;
  UseVecMode: Boolean;
  TargetBytes: TBytes;
  TmpSample: TSampleItem;
  EffectiveQuery, LowerQ: string;
  WantDuplicates: Boolean;

  procedure AddTextParam(const S: string);
  begin
    Inc(BindCount);
    SetLength(BindTexts, BindCount);
    SetLength(BindTypes, BindCount);
    SetLength(BindInts, BindCount);
    SetLength(BindFloats, BindCount);
    BindTypes[BindCount - 1] := 0;
    BindTexts[BindCount - 1] := S;
  end;

  procedure AddIntParam(V: Int64);
  begin
    Inc(BindCount);
    SetLength(BindTexts, BindCount);
    SetLength(BindTypes, BindCount);
    SetLength(BindInts, BindCount);
    SetLength(BindFloats, BindCount);
    BindTypes[BindCount - 1] := 1;
    BindInts[BindCount - 1] := V;
  end;

  procedure AddFloatParam(V: Double);
  begin
    Inc(BindCount);
    SetLength(BindTexts, BindCount);
    SetLength(BindTypes, BindCount);
    SetLength(BindInts, BindCount);
    SetLength(BindFloats, BindCount);
    BindTypes[BindCount - 1] := 2;
    BindFloats[BindCount - 1] := V;
  end;

  function FindSim(Id: Int64): Single;
  var
    K: Integer;
  begin
    Result := 0.0;
    for K := 0 to High(SimMap) do
      if SimMap[K].SampleId = Id then
      begin
        Result := SimMap[K].Similarity;
        Exit;
      end;
  end;

begin
  SetLength(Result, 0);
  SetLength(SimMap, 0);
  UseVecMode := False;

  // Detect duplicate-search keyword (dup, duplicate, duplicates, dup:<text>)
  EffectiveQuery := Trim(Filter.QueryText);
  LowerQ := LowerCase(EffectiveQuery);
  WantDuplicates := Filter.DuplicatesOnly;
  if (LowerQ = 'dup') or (LowerQ = 'duplicate') or (LowerQ = 'duplicates') then
  begin
    WantDuplicates := True;
    EffectiveQuery := '';
  end
  else if Copy(LowerQ, 1, 4) = 'dup:' then
  begin
    WantDuplicates := True;
    EffectiveQuery := Trim(Copy(EffectiveQuery, 5, Length(EffectiveQuery)));
  end
  else if Copy(LowerQ, 1, 10) = 'duplicate:' then
  begin
    WantDuplicates := True;
    EffectiveQuery := Trim(Copy(EffectiveQuery, 11, Length(EffectiveQuery)));
  end
  else if Copy(LowerQ, 1, 11) = 'duplicates:' then
  begin
    WantDuplicates := True;
    EffectiveQuery := Trim(Copy(EffectiveQuery, 12, Length(EffectiveQuery)));
  end;

  FDb.Lock;
  try
    // Vector similarity pre-query if requested
    if (Filter.SearchMode = smSimilarAudio) and (Filter.SimilarToSampleId > 0) then
    begin
      Stmt := FDb.Prepare('SELECT audio_embedding FROM samples WHERE id = ?;');
      try
        sqlite3_bind_int64(Stmt, 1, Filter.SimilarToSampleId);
        if sqlite3_step(Stmt) = SQLITE_ROW then
        begin
          TargetBytes := SqliteStmtBlob(Stmt, 0);
          if (Length(TargetBytes) = AUDIO_EMBEDDING_DIM) or
             (Length(TargetBytes) >= AUDIO_EMBEDDING_DIM * SizeOf(Single)) then
          begin
            VecQuery := BytesToVector(TargetBytes, AUDIO_EMBEDDING_DIM);
            VecMatches := SearchSimilarVectors(FDb, VecQuery, True,
              Filter.SimilarToSampleId, Max(200, Filter.Limit));
            SimMap := VecMatches;
            UseVecMode := True;
          end;
        end;
      finally
        sqlite3_finalize(Stmt);
      end;
      if not UseVecMode then Exit;
    end
    else if (Filter.SearchMode = smSemanticText) and (EffectiveQuery <> '') then
    begin
      VecQuery := BuildTextQueryEmbedding(EffectiveQuery);
      VecMatches := SearchSimilarVectors(FDb, VecQuery, False, 0, Max(200, Filter.Limit));
      SimMap := VecMatches;
      UseVecMode := True;
    end;

    BindCount := 0;
    WhereClause := ' WHERE 1=1 ';

    if WantDuplicates then
    begin
      WhereClause := WhereClause +
        ' AND ((s.file_hash <> '''' AND s.file_hash IN (' +
        '        SELECT file_hash FROM samples WHERE file_hash <> '''' GROUP BY file_hash HAVING COUNT(*) > 1' +
        '      )) OR EXISTS (' +
        '        SELECT 1 FROM samples s2 WHERE s2.id <> s.id AND s2.file_name = s.file_name AND s2.duration_ms = s.duration_ms' +
        '      )) ';
    end;

    if UseVecMode then
    begin
      if Length(SimMap) = 0 then Exit;
      WhereClause := WhereClause + ' AND s.id IN (';
      for I := 0 to High(SimMap) do
      begin
        if I > 0 then WhereClause := WhereClause + ',';
        WhereClause := WhereClause + IntToStr(SimMap[I].SampleId);
      end;
      WhereClause := WhereClause + ') ';
    end;

    if (not UseVecMode) and (EffectiveQuery <> '') then
    begin
      if FDb.Fts5Enabled and FDb.Fts5Trigram and (Length(EffectiveQuery) >= 3) then
      begin
        WhereClause := WhereClause +
          ' AND (s.id IN (SELECT rowid FROM samples_fts WHERE samples_fts MATCH ?) OR s.tags LIKE ?) ';
        AddTextParam('"' + StringReplace(EffectiveQuery, '"', '""', [rfReplaceAll]) + '"');
        AddTextParam('%' + EffectiveQuery + '%');
      end
      else
      begin
        WhereClause := WhereClause +
          ' AND (s.file_name LIKE ? OR s.full_path LIKE ? OR s.virtual_path LIKE ? OR s.tags LIKE ?) ';
        AddTextParam('%' + EffectiveQuery + '%');
        AddTextParam('%' + EffectiveQuery + '%');
        AddTextParam('%' + EffectiveQuery + '%');
        AddTextParam('%' + EffectiveQuery + '%');
      end;
    end;

    if Trim(Filter.LibraryFilterText) <> '' then
    begin
      WhereClause := WhereClause +
        ' AND (s.file_name LIKE ? OR s.full_path LIKE ? OR s.virtual_path LIKE ?) ';
      AddTextParam('%' + Trim(Filter.LibraryFilterText) + '%');
      AddTextParam('%' + Trim(Filter.LibraryFilterText) + '%');
      AddTextParam('%' + Trim(Filter.LibraryFilterText) + '%');
    end;

    if Filter.FolderId > 0 then
    begin
      if Filter.IncludeSubfolders then
      begin
        FolderVPath := '';
        Stmt := FDb.Prepare('SELECT virtual_path FROM folders WHERE id = ?;');
        try
          sqlite3_bind_int64(Stmt, 1, Filter.FolderId);
          if sqlite3_step(Stmt) = SQLITE_ROW then
            FolderVPath := SqliteStmtText(Stmt, 0);
        finally
          sqlite3_finalize(Stmt);
        end;
        if FolderVPath <> '' then
        begin
          WhereClause := WhereClause + ' AND (s.folder_id = ? OR s.virtual_path LIKE ?) ';
          AddIntParam(Filter.FolderId);
          AddTextParam(FolderVPath + '/%');
        end
        else
        begin
          WhereClause := WhereClause + ' AND s.folder_id = ? ';
          AddIntParam(Filter.FolderId);
        end;
      end
      else
      begin
        WhereClause := WhereClause + ' AND s.folder_id = ? ';
        AddIntParam(Filter.FolderId);
      end;
    end;

    if Trim(Filter.Genre) <> '' then
    begin
      WhereClause := WhereClause + ' AND s.genre = ? ';
      AddTextParam(Trim(Filter.Genre));
    end;
    if Trim(Filter.Instrument) <> '' then
    begin
      WhereClause := WhereClause + ' AND s.instrument = ? ';
      AddTextParam(Trim(Filter.Instrument));
    end;
    if Trim(Filter.MusicalKey) <> '' then
    begin
      WhereClause := WhereClause + ' AND s.musical_key = ? ';
      AddTextParam(Trim(Filter.MusicalKey));
    end;
    if Trim(Filter.SampleType) <> '' then
    begin
      WhereClause := WhereClause + ' AND s.sample_type = ? ';
      AddTextParam(Trim(Filter.SampleType));
    end;
    if Trim(Filter.FileExt) <> '' then
    begin
      WhereClause := WhereClause + ' AND s.file_ext = ? ';
      AddTextParam(LowerCase(Trim(Filter.FileExt)));
    end;
    if Trim(Filter.CatalogName) <> '' then
    begin
      WhereClause := WhereClause +
        ' AND EXISTS (SELECT 1 FROM sample_catalogs sc JOIN catalogs c ON c.id = sc.catalog_id ' +
        '             WHERE sc.sample_id = s.id AND c.name = ?) ';
      AddTextParam(Trim(Filter.CatalogName));
    end;
    if Filter.BpmMin > 0 then
    begin
      WhereClause := WhereClause + ' AND s.bpm >= ? ';
      AddFloatParam(Filter.BpmMin);
    end;
    if Filter.BpmMax > 0 then
    begin
      WhereClause := WhereClause + ' AND s.bpm <= ? ';
      AddFloatParam(Filter.BpmMax);
    end;

    SQL :=
      'SELECT s.id, s.folder_id, s.file_name, s.full_path, s.virtual_path, s.file_ext, ' +
      '       s.file_size, s.file_mtime, s.duration_ms, s.sample_rate, s.channels, s.bit_depth, ' +
      '       s.genre, s.instrument, s.musical_key, s.bpm, s.sample_type, s.cover_path, ' +
      '       COALESCE((SELECT GROUP_CONCAT(c.name, '', '') FROM catalogs c ' +
      '                 JOIN sample_catalogs sc ON sc.catalog_id = c.id WHERE sc.sample_id = s.id), ''''), ' +
      '       NULL, s.file_hash, s.tags ' +
      'FROM samples s ' + WhereClause;
    if WantDuplicates then
      SQL := SQL + 'ORDER BY s.file_hash DESC, s.file_name ASC, s.duration_ms ASC'
    else
      SQL := SQL + 'ORDER BY s.virtual_path ASC, s.file_name ASC';
    if Filter.Limit > 0 then
    begin
      SQL := SQL + ' LIMIT ?;';
      AddIntParam(Filter.Limit);
    end
    else
      SQL := SQL + ';';

    Cnt := 0;
    Cap := 128;
    SetLength(Result, Cap);

    Stmt := FDb.Prepare(SQL);
    try
      for I := 0 to BindCount - 1 do
      begin
        case BindTypes[I] of
          0: SqliteBindStr(Stmt, I + 1, BindTexts[I]);
          1: sqlite3_bind_int64(Stmt, I + 1, BindInts[I]);
          2: sqlite3_bind_double(Stmt, I + 1, BindFloats[I]);
        end;
      end;

      while sqlite3_step(Stmt) = SQLITE_ROW do
      begin
        if Cnt >= Cap then
        begin
          Cap := Cap * 2;
          SetLength(Result, Cap);
        end;
        Result[Cnt] := ReadSampleFromStmt(Stmt, False);
        if UseVecMode then
          Result[Cnt].SimilarityScore := FindSim(Result[Cnt].Id);
        Inc(Cnt);
      end;
    finally
      sqlite3_finalize(Stmt);
    end;
    SetLength(Result, Cnt);
  finally
    FDb.Unlock;
  end;

  if UseVecMode and (Length(Result) > 1) then
  begin
    for I := 1 to High(Result) do
    begin
      Cnt := I;
      while (Cnt > 0) and (Result[Cnt].SimilarityScore > Result[Cnt - 1].SimilarityScore) do
      begin
        TmpSample := Result[Cnt];
        Result[Cnt] := Result[Cnt - 1];
        Result[Cnt - 1] := TmpSample;
        Dec(Cnt);
      end;
    end;
  end;
end;

procedure TSampleRepository.GetFacetLists(var Facets: TFacetLists);
  procedure FillList(const SQL: string; List: TStringList);
  var
    Stmt: PSQLite3Stmt;
    Val: string;
  begin
    List.Clear;
    Stmt := FDb.Prepare(SQL);
    try
      while sqlite3_step(Stmt) = SQLITE_ROW do
      begin
        Val := Trim(SqliteStmtText(Stmt, 0));
        if Val <> '' then
          List.Add(Val);
      end;
    finally
      sqlite3_finalize(Stmt);
    end;
  end;
begin
  FDb.Lock;
  try
    FillList('SELECT DISTINCT genre FROM samples WHERE genre <> '''' ORDER BY genre;', Facets.Genres);
    FillList('SELECT DISTINCT instrument FROM samples WHERE instrument <> '''' ORDER BY instrument;', Facets.Instruments);
    FillList('SELECT DISTINCT musical_key FROM samples WHERE musical_key <> '''' ORDER BY musical_key;', Facets.Keys);
    FillList('SELECT DISTINCT name FROM catalogs ORDER BY name;', Facets.Catalogs);
    FillList('SELECT DISTINCT file_ext FROM samples WHERE file_ext <> '''' ORDER BY file_ext;', Facets.Formats);
  finally
    FDb.Unlock;
  end;
end;

end.
