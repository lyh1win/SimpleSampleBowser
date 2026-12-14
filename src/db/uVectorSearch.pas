unit uVectorSearch;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Math, uTypes, uSqlite3Api, uSqliteDatabase, uVectorEmbedder;

type
  TVectorMatch = record
    SampleId: Int64;
    Similarity: Single;
  end;
  TVectorMatchArray = array of TVectorMatch;

procedure UpsertSampleVectors(Db: TSqliteDatabase; SampleId: Int64;
  const TextVec, AudioVec: TFloatVector);

function SearchSimilarVectors(Db: TSqliteDatabase; const QueryVec: TFloatVector;
  UseAudioVec: Boolean; ExcludeSampleId: Int64; TopK: Integer): TVectorMatchArray;

implementation

procedure UpsertSampleVectors(Db: TSqliteDatabase; SampleId: Int64;
  const TextVec, AudioVec: TFloatVector);
var
  Stmt: PSQLite3Stmt;
  Bytes: TBytes;
begin
  if not Db.Vec0Loaded then
    Exit;

  if Length(AudioVec) = AUDIO_EMBEDDING_DIM then
  begin
    Bytes := VectorToFloat32Bytes(AudioVec);
    Stmt := Db.Prepare('INSERT OR REPLACE INTO vec_samples_audio(sample_id, embedding) VALUES (?, ?);');
    try
      sqlite3_bind_int64(Stmt, 1, SampleId);
      SqliteBindBytes(Stmt, 2, Bytes);
      sqlite3_step(Stmt);
    finally
      sqlite3_finalize(Stmt);
    end;
  end;

  if Length(TextVec) = TEXT_EMBEDDING_DIM then
  begin
    Bytes := VectorToFloat32Bytes(TextVec);
    Stmt := Db.Prepare('INSERT OR REPLACE INTO vec_samples_text(sample_id, embedding) VALUES (?, ?);');
    try
      sqlite3_bind_int64(Stmt, 1, SampleId);
      SqliteBindBytes(Stmt, 2, Bytes);
      sqlite3_step(Stmt);
    finally
      sqlite3_finalize(Stmt);
    end;
  end;
end;

procedure SortMatchesDesc(var Arr: TVectorMatchArray);
  procedure QuickSort(L, R: Integer);
  var
    I, J: Integer;
    Pivot: Single;
    Tmp: TVectorMatch;
  begin
    I := L;
    J := R;
    Pivot := Arr[(L + R) div 2].Similarity;
    repeat
      while Arr[I].Similarity > Pivot do Inc(I);
      while Arr[J].Similarity < Pivot do Dec(J);
      if I <= J then
      begin
        Tmp := Arr[I];
        Arr[I] := Arr[J];
        Arr[J] := Tmp;
        Inc(I);
        Dec(J);
      end;
    until I > J;
    if L < J then QuickSort(L, J);
    if I < R then QuickSort(I, R);
  end;
begin
  if Length(Arr) > 1 then
    QuickSort(0, High(Arr));
end;

function SearchSimilarVectors(Db: TSqliteDatabase; const QueryVec: TFloatVector;
  UseAudioVec: Boolean; ExcludeSampleId: Int64; TopK: Integer): TVectorMatchArray;
var
  Stmt: PSQLite3Stmt;
  Bytes: TBytes;
  TableName, ColName: string;
  ExpectedDim: Integer;
  Count, Cap: Integer;
  SampleId: Int64;
  Dist: Double;
  CandVec: TFloatVector;
  Sim: Single;
begin
  SetLength(Result, 0);
  if Length(QueryVec) = 0 then
    Exit;

  if UseAudioVec then
  begin
    TableName := 'vec_samples_audio';
    ColName := 'audio_embedding';
    ExpectedDim := AUDIO_EMBEDDING_DIM;
  end
  else
  begin
    TableName := 'vec_samples_text';
    ColName := 'text_embedding';
    ExpectedDim := TEXT_EMBEDDING_DIM;
  end;

  if TopK <= 0 then
    TopK := 200;

  Count := 0;
  Cap := 256;
  SetLength(Result, Cap);

  if Db.Vec0Loaded then
  begin
    Bytes := VectorToFloat32Bytes(QueryVec);
    Stmt := Db.Prepare(Format(
      'SELECT sample_id, distance FROM %s WHERE embedding MATCH ? AND k = ? ORDER BY distance;',
      [TableName]));
    try
      SqliteBindBytes(Stmt, 1, Bytes);
      sqlite3_bind_int(Stmt, 2, TopK + 1);
      while sqlite3_step(Stmt) = SQLITE_ROW do
      begin
        SampleId := sqlite3_column_int64(Stmt, 0);
        if SampleId = ExcludeSampleId then
          Continue;
        Dist := sqlite3_column_double(Stmt, 1);
        if Count >= Cap then
        begin
          Cap := Cap * 2;
          SetLength(Result, Cap);
        end;
        Result[Count].SampleId := SampleId;
        Result[Count].Similarity := Single(1.0 - Dist);
        Inc(Count);
      end;
    finally
      sqlite3_finalize(Stmt);
    end;
    SetLength(Result, Count);
    Exit;
  end;

  // Native Pascal cosine similarity fallback over packed Float32 BLOBs
  Stmt := Db.Prepare(Format(
    'SELECT id, %s FROM samples WHERE %s IS NOT NULL;', [ColName, ColName]));
  try
    while sqlite3_step(Stmt) = SQLITE_ROW do
    begin
      SampleId := sqlite3_column_int64(Stmt, 0);
      if SampleId = ExcludeSampleId then
        Continue;
      Bytes := SqliteStmtBlob(Stmt, 1);
      if (Length(Bytes) <> ExpectedDim) and (Length(Bytes) < ExpectedDim * SizeOf(Single)) then
        Continue;
      CandVec := BytesToVector(Bytes, ExpectedDim);
      Sim := CosineSimilarity(QueryVec, CandVec);
      if Sim > 0.01 then
      begin
        if Count >= Cap then
        begin
          Cap := Cap * 2;
          SetLength(Result, Cap);
        end;
        Result[Count].SampleId := SampleId;
        Result[Count].Similarity := Sim;
        Inc(Count);
      end;
    end;
  finally
    sqlite3_finalize(Stmt);
  end;

  SetLength(Result, Count);
  SortMatchesDesc(Result);
  if Length(Result) > TopK then
    SetLength(Result, TopK);
end;

end.
