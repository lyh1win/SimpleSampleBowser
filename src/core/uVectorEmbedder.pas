unit uVectorEmbedder;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Math, uTypes;

function BuildTextEmbedding(const FullPath, FileName, Genre, Instrument,
  MusicalKey, SampleTypeStr, CatalogNames: string; const Tags: string = ''): TFloatVector;
function BuildTextQueryEmbedding(const QueryText: string): TFloatVector;
function BuildAudioEmbeddingFromMono(const Samples: array of Single;
  SampleRate: Integer): TFloatVector;

procedure NormalizeVector(var Vec: TFloatVector);
function CosineSimilarity(const A, B: TFloatVector): Single;
function VectorToBytes(const Vec: TFloatVector): TBytes;
function VectorToFloat32Bytes(const Vec: TFloatVector): TBytes;
function VectorToQuantizedBytes(const Vec: TFloatVector): TBytes;
function BytesToVector(const Data: TBytes; ExpectedDim: Integer): TFloatVector;

implementation

function FNV1aHash(const S: string): Cardinal;
var
  I: Integer;
begin
  Result := 2166136261;
  for I := 1 to Length(S) do
  begin
    Result := Result xor Ord(S[I]);
    Result := Cardinal(QWord(Result) * 16777619);
  end;
end;

procedure AddHashedFeature(var Vec: TFloatVector; const Feature: string; Weight: Single);
var
  H: Cardinal;
  Idx: Integer;
  Sign: Single;
begin
  if (Feature = '') or (Length(Vec) = 0) then
    Exit;
  H := FNV1aHash(Feature);
  Idx := Integer(H mod Cardinal(Length(Vec)));
  if ((H shr 31) and 1) = 0 then
    Sign := 1.0
  else
    Sign := -1.0;
  Vec[Idx] := Vec[Idx] + Sign * Weight;
end;

procedure AddTokenAndNGrams(var Vec: TFloatVector; const Token: string; Weight: Single);
var
  I: Integer;
  Lower: string;
begin
  Lower := LowerCase(Trim(Token));
  if Lower = '' then
    Exit;
  AddHashedFeature(Vec, 'w:' + Lower, Weight * 1.5);
  if Length(Lower) >= 3 then
  begin
    for I := 1 to Length(Lower) - 2 do
      AddHashedFeature(Vec, 'g3:' + Copy(Lower, I, 3), Weight * 0.65);
  end;
end;

procedure TokenizeAndAdd(var Vec: TFloatVector; const Text: string; Weight: Single);
var
  I, StartPos: Integer;
  Ch: Char;
  Tok: string;
begin
  StartPos := 0;
  for I := 1 to Length(Text) + 1 do
  begin
    if I <= Length(Text) then
      Ch := Text[I]
    else
      Ch := ' ';

    if Ch in ['A'..'Z', 'a'..'z', '0'..'9', '#'] then
    begin
      if StartPos = 0 then
        StartPos := I;
    end
    else
    begin
      if StartPos > 0 then
      begin
        Tok := Copy(Text, StartPos, I - StartPos);
        AddTokenAndNGrams(Vec, Tok, Weight);
        StartPos := 0;
      end;
    end;
  end;
end;

procedure NormalizeVector(var Vec: TFloatVector);
var
  I: Integer;
  SumSq, Norm: Double;
begin
  SumSq := 0.0;
  for I := 0 to High(Vec) do
    SumSq := SumSq + Double(Vec[I]) * Double(Vec[I]);
  if SumSq <= 1e-12 then
    Exit;
  Norm := Sqrt(SumSq);
  for I := 0 to High(Vec) do
    Vec[I] := Single(Double(Vec[I]) / Norm);
end;

function BuildTextEmbedding(const FullPath, FileName, Genre, Instrument,
  MusicalKey, SampleTypeStr, CatalogNames: string; const Tags: string): TFloatVector;
begin
  SetLength(Result, TEXT_EMBEDDING_DIM);
  FillChar(Result[0], TEXT_EMBEDDING_DIM * SizeOf(Single), 0);

  TokenizeAndAdd(Result, ChangeFileExt(FileName, ''), 2.0);
  TokenizeAndAdd(Result, ExtractFilePath(FullPath), 1.0);
  if Genre <> '' then
    AddTokenAndNGrams(Result, 'genre_' + Genre, 2.2);
  if Instrument <> '' then
    AddTokenAndNGrams(Result, 'inst_' + Instrument, 2.4);
  if MusicalKey <> '' then
    AddTokenAndNGrams(Result, 'key_' + MusicalKey, 1.8);
  if SampleTypeStr <> '' then
    AddTokenAndNGrams(Result, 'type_' + SampleTypeStr, 1.8);
  if CatalogNames <> '' then
    TokenizeAndAdd(Result, CatalogNames, 1.6);
  if Tags <> '' then
    TokenizeAndAdd(Result, Tags, 2.2);

  NormalizeVector(Result);
end;

function BuildTextQueryEmbedding(const QueryText: string): TFloatVector;
begin
  SetLength(Result, TEXT_EMBEDDING_DIM);
  FillChar(Result[0], TEXT_EMBEDDING_DIM * SizeOf(Single), 0);
  TokenizeAndAdd(Result, QueryText, 2.0);
  NormalizeVector(Result);
end;

function BuildAudioEmbeddingFromMono(const Samples: array of Single;
  SampleRate: Integer): TFloatVector;
const
  BANDS = 16;
  SEGMENTS = 16;
var
  N, I, Seg, SegStart, SegEnd, ZCR, Step, J: Integer;
  SumSq, AbsSum, Peak, SegEnergy, PrevSample, CurSample: Double;
  AttackEnergy, TailEnergy, DiffSum: Double;
  BandEnergy: array[0..BANDS - 1] of Double;
  BandCount: array[0..BANDS - 1] of Integer;
  Idx: Integer;
  AttackLen: Integer;
  FftLikeBin: Integer;
begin
  SetLength(Result, AUDIO_EMBEDDING_DIM);
  FillChar(Result[0], AUDIO_EMBEDDING_DIM * SizeOf(Single), 0);

  N := Length(Samples);
  if (N <= 0) or (SampleRate <= 0) then
    Exit;

  // 1) Temporal envelope across 16 segments (dims 0..15)
  for Seg := 0 to SEGMENTS - 1 do
  begin
    SegStart := (Int64(Seg) * N) div SEGMENTS;
    SegEnd := (Int64(Seg + 1) * N) div SEGMENTS;
    SegEnergy := 0.0;
    if SegEnd > SegStart then
    begin
      for I := SegStart to SegEnd - 1 do
        SegEnergy := SegEnergy + Double(Samples[I]) * Double(Samples[I]);
      Result[Seg] := Sqrt(SegEnergy / (SegEnd - SegStart));
    end;
  end;

  // 2) Global RMS, Peak, Crest, ZCR, Attack/Tail ratio, Flux (dims 16..31)
  SumSq := 0.0;
  AbsSum := 0.0;
  Peak := 0.0;
  ZCR := 0;
  DiffSum := 0.0;
  PrevSample := Samples[0];

  for I := 0 to N - 1 do
  begin
    CurSample := Samples[I];
    SumSq := SumSq + CurSample * CurSample;
    AbsSum := AbsSum + Abs(CurSample);
    if Abs(CurSample) > Peak then
      Peak := Abs(CurSample);
    if I > 0 then
    begin
      if ((PrevSample >= 0) and (CurSample < 0)) or ((PrevSample < 0) and (CurSample >= 0)) then
        Inc(ZCR);
      DiffSum := DiffSum + Abs(CurSample - PrevSample);
    end;
    PrevSample := CurSample;
  end;

  AttackLen := Min(N, Max(1, SampleRate div 20)); // first 50 ms
  AttackEnergy := 0.0;
  for I := 0 to AttackLen - 1 do
    AttackEnergy := AttackEnergy + Double(Samples[I]) * Double(Samples[I]);
  AttackEnergy := Sqrt(AttackEnergy / AttackLen);

  TailEnergy := 0.0;
  if N > AttackLen then
  begin
    for I := AttackLen to N - 1 do
      TailEnergy := TailEnergy + Double(Samples[I]) * Double(Samples[I]);
    TailEnergy := Sqrt(TailEnergy / (N - AttackLen));
  end;

  Result[16] := Sqrt(SumSq / N);
  Result[17] := Peak;
  if Result[16] > 1e-6 then
    Result[18] := Min(10.0, Peak / Result[16]) / 10.0;
  Result[19] := Single(ZCR) / Single(N);
  Result[20] := Single(DiffSum / N);
  Result[21] := AttackEnergy;
  Result[22] := TailEnergy;
  if (AttackEnergy + TailEnergy) > 1e-6 then
    Result[23] := AttackEnergy / (AttackEnergy + TailEnergy);
  Result[24] := Min(1.0, Single(N) / Single(SampleRate * 8)); // normalized duration up to 8s

  // 3) Lightweight multi-band zero-crossing / derivative spectrum proxy (dims 32..63)
  for I := 0 to BANDS - 1 do
  begin
    BandEnergy[I] := 0.0;
    BandCount[I] := 0;
  end;

  Step := Max(1, N div 4096);
  I := 0;
  while I < N - 1 do
  begin
    CurSample := Samples[I];
    PrevSample := Samples[I + 1];
    // Estimate local frequency proxy from slope-to-amplitude ratio
    if Abs(CurSample) + Abs(PrevSample) > 1e-4 then
      FftLikeBin := Min(BANDS - 1, Trunc(Abs(PrevSample - CurSample) / (Abs(CurSample) + Abs(PrevSample) + 1e-4) * BANDS))
    else
      FftLikeBin := 0;
    BandEnergy[FftLikeBin] := BandEnergy[FftLikeBin] + Abs(CurSample);
    Inc(BandCount[FftLikeBin]);
    Inc(I, Step);
  end;

  for J := 0 to BANDS - 1 do
  begin
    Idx := 32 + J;
    if BandCount[J] > 0 then
      Result[Idx] := BandEnergy[J] / BandCount[J];
    // Second half stores relative distribution
    if AbsSum > 1e-6 then
      Result[48 + J] := BandEnergy[J] / (AbsSum / Step);
  end;

  NormalizeVector(Result);
end;

function CosineSimilarity(const A, B: TFloatVector): Single;
var
  I, Len: Integer;
  Dot: Double;
begin
  Result := 0.0;
  Len := Min(Length(A), Length(B));
  if Len = 0 then
    Exit;
  Dot := 0.0;
  for I := 0 to Len - 1 do
    Dot := Dot + Double(A[I]) * Double(B[I]);
  Result := Single(Dot);
end;

function VectorToFloat32Bytes(const Vec: TFloatVector): TBytes;
var
  ByteLen: SizeInt;
begin
  ByteLen := Length(Vec) * SizeOf(Single);
  SetLength(Result, ByteLen);
  if ByteLen > 0 then
    Move(Vec[0], Result[0], ByteLen);
end;

function VectorToQuantizedBytes(const Vec: TFloatVector): TBytes;
var
  I: Integer;
  Q: ShortInt;
begin
  SetLength(Result, Length(Vec));
  for I := 0 to High(Vec) do
  begin
    Q := ShortInt(EnsureRange(Round(Vec[I] * 127.0), -127, 127));
    Result[I] := Byte(Q);
  end;
end;

function VectorToBytes(const Vec: TFloatVector): TBytes;
begin
  // Default storage format in SQLite BLOBs: compact Int8 quantized (75% smaller)
  Result := VectorToQuantizedBytes(Vec);
end;

function BytesToVector(const Data: TBytes; ExpectedDim: Integer): TFloatVector;
var
  I, AvailDim: Integer;
begin
  SetLength(Result, ExpectedDim);
  if ExpectedDim > 0 then
    FillChar(Result[0], ExpectedDim * SizeOf(Single), 0);
  if Length(Data) = 0 then
    Exit;

  // Compact Int8 quantized format (1 byte per dimension)
  if Length(Data) = ExpectedDim then
  begin
    for I := 0 to ExpectedDim - 1 do
      Result[I] := ShortInt(Data[I]) / 127.0;
    NormalizeVector(Result);
    Exit;
  end;

  // Legacy Float32 format (4 bytes per dimension)
  AvailDim := Length(Data) div SizeOf(Single);
  if AvailDim > ExpectedDim then
    AvailDim := ExpectedDim;
  if AvailDim > 0 then
    Move(Data[0], Result[0], AvailDim * SizeOf(Single));
end;

end.
