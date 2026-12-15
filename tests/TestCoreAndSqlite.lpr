program TestCoreAndSqlite;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Classes, SysUtils, Math,
  uTypes, uMetadataParser, uVectorEmbedder, uWavReader,
  uSqlite3Api, uSqliteDatabase, uVectorSearch, uSampleRepository;

var
  PassCount: Integer = 0;
  FailCount: Integer = 0;

procedure AssertTrue(Cond: Boolean; const Msg: string);
begin
  if Cond then
  begin
    Inc(PassCount);
    WriteLn('[PASS] ', Msg);
  end
  else
  begin
    Inc(FailCount);
    WriteLn('[FAIL] ', Msg);
  end;
end;

procedure WriteTestWav(const FilePath: string; FreqHz: Double; DurationSec: Double;
  SampleRate: Integer = 22050);
var
  FS: TFileStream;
  NumSamples, I: Integer;
  DataSize, RiffSize, ByteRate: Cardinal;
  BlockAlign, BitsPerSample, AudioFmt, Channels: Word;
  Sample16: SmallInt;
  V: Double;
begin
  Channels := 1;
  BitsPerSample := 16;
  AudioFmt := 1;
  BlockAlign := Channels * (BitsPerSample div 8);
  ByteRate := Cardinal(SampleRate) * BlockAlign;
  NumSamples := Round(SampleRate * DurationSec);
  DataSize := Cardinal(NumSamples) * BlockAlign;
  RiffSize := 36 + DataSize;

  FS := TFileStream.Create(FilePath, fmCreate);
  try
    FS.WriteBuffer('RIFF', 4);
    FS.WriteBuffer(RiffSize, 4);
    FS.WriteBuffer('WAVE', 4);
    FS.WriteBuffer('fmt ', 4);
    RiffSize := 16;
    FS.WriteBuffer(RiffSize, 4);
    FS.WriteBuffer(AudioFmt, 2);
    FS.WriteBuffer(Channels, 2);
    FS.WriteBuffer(SampleRate, 4);
    FS.WriteBuffer(ByteRate, 4);
    FS.WriteBuffer(BlockAlign, 2);
    FS.WriteBuffer(BitsPerSample, 2);
    FS.WriteBuffer('data', 4);
    FS.WriteBuffer(DataSize, 4);

    for I := 0 to NumSamples - 1 do
    begin
      V := Sin(2.0 * Pi * FreqHz * (I / SampleRate)) * 0.75;
      Sample16 := Round(V * 32767.0);
      FS.WriteBuffer(Sample16, 2);
    end;
  finally
    FS.Free;
  end;
end;

procedure TestMetadataParser;
var
  Meta: TParsedSampleMetadata;
  Rule: TCatalogRule;
  TmpRoot, TmpSub, TmpArt, TmpPrev, CoverFile, ArtFile, PrevFile, FoundCover: string;
  FS: TFileStream;
begin
  WriteLn('--- Testing Metadata Parser ---');
  Meta := ParseSampleMetadata(
    'D:\Samples\8 Bit Weapon - A Chiptune Odyssey\Loops\128bpm_Am_Synth_Lead_Loop.wav',
    '128bpm_Am_Synth_Lead_Loop.wav', False, 4000);
  AssertTrue(Meta.Genre = 'Chiptune', 'Genre parsed as Chiptune (got: ' + Meta.Genre + ')');
  AssertTrue(Meta.Instrument = 'Lead', 'Instrument parsed as Lead (got: ' + Meta.Instrument + ')');
  AssertTrue(Meta.MusicalKey = 'A Minor', 'Key parsed as A Minor (got: ' + Meta.MusicalKey + ')');
  AssertTrue(Abs(Meta.BPM - 128) < 0.1, 'BPM parsed as 128');
  AssertTrue(Meta.SampleType = stLoop, 'SampleType parsed as stLoop');

  Meta := ParseSampleMetadata(
    'D:\Samples\TrapPack\Drums\Heavy_Kick_F#m_OneShot.wav',
    'Heavy_Kick_F#m_OneShot.wav', False, 500);
  AssertTrue(Meta.Genre = 'Trap', 'Genre parsed as Trap (got: ' + Meta.Genre + ')');
  AssertTrue(Meta.Instrument = 'Kick', 'Instrument parsed as Kick (got: ' + Meta.Instrument + ')');
  AssertTrue(Meta.MusicalKey = 'F# Minor', 'Key parsed as F# Minor (got: ' + Meta.MusicalKey + ')');
  AssertTrue(Meta.SampleType = stOneShot, 'SampleType parsed as stOneShot');

  Rule.Pattern := 'Chiptune Odyssey';
  Rule.MatchTarget := 'path';
  Rule.IsRegex := False;
  AssertTrue(MatchesCatalogRule(Rule,
    'D:\Samples\8 Bit Weapon - A Chiptune Odyssey\Loops\lead.wav', 'lead.wav'),
    'Catalog path rule matches');

  // Test cover image resolution: artwork/preview priority + first jpg/png fallback
  TmpRoot := IncludeTrailingPathDelimiter(GetTempDir) + 'sb_test_cover';
  TmpSub := IncludeTrailingPathDelimiter(TmpRoot) + 'Loops';
  TmpArt := IncludeTrailingPathDelimiter(TmpRoot) + 'Artwork';
  TmpPrev := IncludeTrailingPathDelimiter(TmpRoot) + 'Preview';
  ForceDirectories(TmpSub);
  CoverFile := IncludeTrailingPathDelimiter(TmpRoot) + 'cover.png';
  ArtFile := IncludeTrailingPathDelimiter(TmpArt) + 'pack_art.jpg';
  PrevFile := IncludeTrailingPathDelimiter(TmpPrev) + 'thumb.png';
  FS := TFileStream.Create(CoverFile, fmCreate);
  FS.Free;
  try
    // Fallback when no artwork/preview folder exists
    FoundCover := FindCoverImageForFolder(TmpSub, TmpRoot);
    AssertTrue(SameText(FoundCover, CoverFile), 'Fallback first jpg/png resolved from parent pack folder');

    // Preview folder takes priority over root image
    ForceDirectories(TmpPrev);
    FS := TFileStream.Create(PrevFile, fmCreate);
    FS.Free;
    FoundCover := FindCoverImageForFolder(TmpSub, TmpRoot);
    AssertTrue(SameText(FoundCover, PrevFile), 'Preview folder png prioritized over root cover');

    // Artwork folder (sorted before Preview) takes priority over root cover
    ForceDirectories(TmpArt);
    FS := TFileStream.Create(ArtFile, fmCreate);
    FS.Free;
    FoundCover := FindCoverImageForFolder(TmpSub, TmpRoot);
    AssertTrue(SameText(FoundCover, ArtFile), 'Artwork folder jpg prioritized over root cover');
  finally
    if FileExists(ArtFile) then DeleteFile(ArtFile);
    if FileExists(PrevFile) then DeleteFile(PrevFile);
    if FileExists(CoverFile) then DeleteFile(CoverFile);
    if DirectoryExists(TmpArt) then RemoveDir(TmpArt);
    if DirectoryExists(TmpPrev) then RemoveDir(TmpPrev);
    if DirectoryExists(TmpSub) then RemoveDir(TmpSub);
    if DirectoryExists(TmpRoot) then RemoveDir(TmpRoot);
  end;
end;

procedure TestWavAndVectors;
var
  Wav1, Wav2: string;
  Info1, Info2: TWavInfo;
  Vec1, Vec2, T1, T2: TFloatVector;
  SimAudio, SimText: Single;
begin
  WriteLn('--- Testing WAV Reader & Vector Embedder ---');
  Wav1 := IncludeTrailingPathDelimiter(GetTempDir) + 'sb_test_440.wav';
  Wav2 := IncludeTrailingPathDelimiter(GetTempDir) + 'sb_test_445.wav';
  WriteTestWav(Wav1, 440.0, 0.5);
  WriteTestWav(Wav2, 445.0, 0.5);
  try
    Info1 := ReadWavInfoAndPeaks(Wav1, True);
    Info2 := ReadWavInfoAndPeaks(Wav2, True);
    AssertTrue(Info1.Valid, 'WAV 1 parsed as valid');
    AssertTrue((Info1.DurationMs >= 490) and (Info1.DurationMs <= 510),
      'WAV 1 duration ~500ms (got ' + IntToStr(Info1.DurationMs) + ')');
    AssertTrue(Length(Info1.WaveformPeaks) = WAVEFORM_PEAK_COUNT, 'Waveform peaks count = 512');

    Vec1 := BuildAudioEmbeddingFromMono(Info1.MonoSamples, Info1.SampleRate);
    Vec2 := BuildAudioEmbeddingFromMono(Info2.MonoSamples, Info2.SampleRate);
    AssertTrue(Length(Vec1) = AUDIO_EMBEDDING_DIM, 'Audio embedding dim = 64');
    SimAudio := CosineSimilarity(Vec1, Vec2);
    AssertTrue(SimAudio > 0.90, 'Similar sine tones have high cosine similarity (' + FloatToStr(SimAudio) + ')');

    T1 := BuildTextEmbedding('D:\Packs\Chiptune\lead_loop.wav', 'lead_loop.wav', 'Chiptune', 'Lead', 'A Minor', 'loop', '8 Bit');
    T2 := BuildTextQueryEmbedding('chiptune lead loop');
    SimText := CosineSimilarity(T1, T2);
    AssertTrue(SimText > 0.30, 'Text query matches sample text embedding (' + FloatToStr(SimText) + ')');
  finally
    DeleteFile(Wav1);
    DeleteFile(Wav2);
  end;
end;

procedure TestSqliteRepository;
var
  DbPath: string;
  Db: TSqliteDatabase;
  Repo: TSampleRepository;
  Rules: TCatalogRuleArray;
  FolderId: Int64;
  S1, S2, S3: TSampleItem;
  Filter: TSearchFilter;
  Res: TSampleArray;
  Facets: TFacetLists;
  Roots: TFolderArray;
  SeenSamples, SeenFolders: TStringList;
  QId, QSize, QMTime, BeforeSz, AfterSz: Int64;
  QCover: string;
  Pruned, TaggedCnt: Integer;
  TagIds: array of Int64;
  PeaksOut: TWaveformPeaks;
begin
  WriteLn('--- Testing Embedded SQLite Repository ---');
  if not LoadSqliteLibrary('') then
  begin
    WriteLn('[SKIP] sqlite3.dll not found next to test binary; skipping SQLite runtime tests.');
    Exit;
  end;
  WriteLn('[INFO] Loaded SQLite from: ', LoadedSqliteDllPath);

  DbPath := IncludeTrailingPathDelimiter(GetTempDir) + 'sb_test_lib.db';
  if FileExists(DbPath) then DeleteFile(DbPath);

  Db := TSqliteDatabase.Create;
  Repo := TSampleRepository.Create(Db);
  try
    AssertTrue(Db.Open(DbPath), 'SQLite DB opened in WAL mode');
    WriteLn('[INFO] FTS5=', Db.Fts5Enabled, ' Trigram=', Db.Fts5Trigram, ' Vec0=', Db.Vec0Loaded);

    Repo.AddCatalogRule('Chiptune Collection', 'Chiptune', 'path', False, 10);
    Rules := Repo.ListCatalogRules;
    AssertTrue(Length(Rules) = 1, 'Catalog rule added');

    FolderId := Repo.UpsertFolder(0, '8 Bit Weapon', '8 Bit Weapon',
      'D:\Packs\8 Bit Weapon', '/ROOT/8 Bit Weapon', 'D:\Packs\8 Bit Weapon\cover.png');
    AssertTrue(FolderId > 0, 'Folder upserted');

    FillChar(S1, SizeOf(S1), 0);
    S1.FolderId := FolderId;
    S1.FileName := '128bpm_Am_Chiptune_Lead_Loop.wav';
    S1.FullPath := 'D:\Packs\8 Bit Weapon\128bpm_Am_Chiptune_Lead_Loop.wav';
    S1.VirtualPath := '/ROOT/8 Bit Weapon/128bpm_Am_Chiptune_Lead_Loop.wav';
    S1.FileExt := 'wav';
    S1.DurationMs := 4000;
    S1.Genre := 'Chiptune';
    S1.Instrument := 'Lead';
    S1.MusicalKey := 'A Minor';
    S1.BPM := 128;
    S1.SampleType := stLoop;
    S1.CoverPath := 'D:\Packs\8 Bit Weapon\cover.png';
    S1.FileHash := 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    SetLength(S1.WaveformPeaks, WAVEFORM_PEAK_COUNT);
    S1.WaveformPeaks[0].MinVal := -50;
    S1.WaveformPeaks[0].MaxVal := 80;
    SetLength(S1.AudioEmbedding, AUDIO_EMBEDDING_DIM);
    S1.AudioEmbedding[0] := 1.0;

    FillChar(S2, SizeOf(S2), 0);
    S2.FolderId := FolderId;
    S2.FileName := 'Heavy_808_Kick_OneShot.wav';
    S2.FullPath := 'D:\Packs\8 Bit Weapon\Heavy_808_Kick_OneShot.wav';
    S2.VirtualPath := '/ROOT/8 Bit Weapon/Heavy_808_Kick_OneShot.wav';
    S2.FileExt := 'wav';
    S2.DurationMs := 450;
    S2.Genre := 'Trap';
    S2.Instrument := 'Kick';
    S2.MusicalKey := '';
    S2.BPM := 0;
    S2.SampleType := stOneShot;
    S2.FileHash := 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
    SetLength(S2.AudioEmbedding, AUDIO_EMBEDDING_DIM);
    S2.AudioEmbedding[1] := 1.0;

    Repo.UpsertSample(S1, Rules, True, '8 Bit Weapon');
    Repo.UpsertSample(S2, Rules, True, '8 Bit Weapon');
    AssertTrue(Repo.GetSampleCount = 2, '2 samples stored in SQLite');

    // Zlib waveform peaks roundtrip
    PeaksOut := Repo.GetSampleWaveformPeaks(S1.Id);
    AssertTrue((Length(PeaksOut) = WAVEFORM_PEAK_COUNT) and (PeaksOut[0].MinVal = -50) and (PeaksOut[0].MaxVal = 80),
      'Zlib-compressed waveform peaks roundtrip exact');

    // Default search mode is Vector (smSemanticText)
    Filter := DefaultSearchFilter;
    AssertTrue(Filter.SearchMode = smSemanticText, 'DefaultSearchFilter uses Vector mode');

    // Exact (Keyword) search by path/filename
    Filter := DefaultSearchFilter;
    Filter.SearchMode := smKeyword;
    Filter.QueryText := 'Chiptune_Lead';
    Res := Repo.SearchSamples(Filter);
    AssertTrue((Length(Res) = 1) and (Res[0].FileName = S1.FileName),
      'Exact path/filename search returned exact sample');

    // Facet filter by Loop/OneShot & Genre
    Filter := DefaultSearchFilter;
    Filter.SampleType := 'one_shot';
    Res := Repo.SearchSamples(Filter);
    AssertTrue((Length(Res) = 1) and (Res[0].Instrument = 'Kick'),
      'One-shot facet filter returned Kick sample');

    // Semantic text vector search (quantized Int8)
    Filter := DefaultSearchFilter;
    Filter.SearchMode := smSemanticText;
    Filter.QueryText := 'chiptune lead';
    Res := Repo.SearchSamples(Filter);
    AssertTrue((Length(Res) >= 1) and (Res[0].FileName = S1.FileName),
      'Quantized Int8 semantic text vector search ranked Chiptune Lead first');

    // Tag All (AddTagToSamples) + Exact search by tag
    SetLength(TagIds, 2);
    TagIds[0] := S1.Id;
    TagIds[1] := S2.Id;
    TaggedCnt := Repo.AddTagToSamples(TagIds, 'favorite, studio');
    AssertTrue(TaggedCnt = 2, 'AddTagToSamples tagged both samples');
    Filter := DefaultSearchFilter;
    Filter.SearchMode := smKeyword;
    Filter.QueryText := 'favorite';
    Res := Repo.SearchSamples(Filter);
    AssertTrue(Length(Res) = 2, 'Searching by newly added tag returned both samples');

    // Duplicate detection by checksum hash & keyword "dup"
    FillChar(S3, SizeOf(S3), 0);
    S3.FolderId := FolderId;
    S3.FileName := 'Renamed_Copy_Lead.wav';
    S3.FullPath := 'D:\Packs\8 Bit Weapon\Renamed_Copy_Lead.wav';
    S3.VirtualPath := '/ROOT/8 Bit Weapon/Renamed_Copy_Lead.wav';
    S3.FileExt := 'wav';
    S3.DurationMs := 4000;
    S3.FileHash := S1.FileHash; // same checksum as S1
    Repo.UpsertSample(S3, Rules, True, '8 Bit Weapon');

    Filter := DefaultSearchFilter;
    Filter.QueryText := 'dup';
    Res := Repo.SearchSamples(Filter);
    AssertTrue(Length(Res) = 2, 'Duplicate search keyword "dup" returned both matching hash samples');
    Repo.RemoveSampleFromLibrary(S3.Id);

    // CompactDatabase (zlib peaks + Int8 vectors + VACUUM)
    Repo.CompactDatabase(BeforeSz, AfterSz);
    AssertTrue(AfterSz > 0, 'CompactDatabase completed cleanly');

    // Facet lists
    Facets.Genres := TStringList.Create;
    Facets.Instruments := TStringList.Create;
    Facets.Keys := TStringList.Create;
    Facets.Catalogs := TStringList.Create;
    Facets.Formats := TStringList.Create;
    try
      Repo.GetFacetLists(Facets);
      AssertTrue(Facets.Genres.Count = 2, 'Facet genres count = 2');
      AssertTrue(Facets.Catalogs.IndexOf('Chiptune Collection') >= 0,
        'Auto-matched catalog Chiptune Collection present');
    finally
      Facets.Genres.Free;
      Facets.Instruments.Free;
      Facets.Keys.Free;
      Facets.Catalogs.Free;
      Facets.Formats.Free;
    end;

    // Resync helpers: GetRootFolders, GetSampleQuickMeta, PruneMissingUnderFolder
    Roots := Repo.GetRootFolders;
    AssertTrue((Length(Roots) = 1) and (Roots[0].Id = FolderId), 'GetRootFolders returned root folder');
    AssertTrue(Repo.GetSampleQuickMeta(S1.FullPath, QId, QSize, QMTime, QCover) and (QId = S1.Id),
      'GetSampleQuickMeta located S1');

    SeenSamples := TStringList.Create;
    SeenFolders := TStringList.Create;
    try
      SeenSamples.Add(S1.FullPath);
      SeenFolders.Add('D:\Packs\8 Bit Weapon');
      Pruned := Repo.PruneMissingUnderFolder('/ROOT/8 Bit Weapon', SeenSamples, SeenFolders);
      AssertTrue((Pruned = 1) and (Repo.GetSampleCount = 1),
        'PruneMissingUnderFolder removed missing sample S2');
    finally
      SeenSamples.Free;
      SeenFolders.Free;
    end;

    // Remove from library (DB only)
    Repo.RemoveSampleFromLibrary(S1.Id);
    AssertTrue(Repo.GetSampleCount = 0, 'RemoveSampleFromLibrary removed S1 from DB');

    Repo.UpsertSample(S2, Rules, True, '8 Bit Weapon');
    AssertTrue(Repo.GetSampleCount = 1, 'S2 re-inserted before folder removal test');
    Pruned := Repo.RemoveFolderFromLibrary(FolderId, '/ROOT/8 Bit Weapon');
    AssertTrue((Pruned = 1) and (Repo.GetSampleCount = 0) and (Length(Repo.GetFolderTree) = 0),
      'RemoveFolderFromLibrary removed folder and samples from DB');
  finally
    Repo.Free;
    Db.Free;
    if FileExists(DbPath) then DeleteFile(DbPath);
  end;
end;

begin
  TestMetadataParser;
  TestWavAndVectors;
  TestSqliteRepository;
  WriteLn;
  WriteLn(Format('=== Summary: %d passed, %d failed ===', [PassCount, FailCount]));
  if FailCount > 0 then
    Halt(1);
end.
