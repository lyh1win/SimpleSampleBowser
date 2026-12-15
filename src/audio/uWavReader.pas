unit uWavReader;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Math, uTypes;

type
  TWavInfo = record
    Valid: Boolean;
    AudioFormat: Word;      // 1 = PCM, 3 = IEEE Float, $FFFE = Extensible
    Channels: Word;
    SampleRate: Cardinal;
    BitsPerSample: Word;
    DurationMs: Integer;
    DataOffset: Int64;
    DataSize: Int64;
    HasSmplLoop: Boolean;
    MonoSamples: array of Single; // normalized -1.0..1.0 (capped for embedding)
    WaveformPeaks: TWaveformPeaks;
  end;

function ReadWavInfoAndPeaks(const FilePath: string;
  DecodeAudioForVector: Boolean = True): TWavInfo;
function BuildPeaksFromMono(const Samples: array of Single): TWaveformPeaks;

implementation

const
  MAX_EMBED_SAMPLES = 44100 * 30; // cap 30s for fast audio embedding

function BuildPeaksFromMono(const Samples: array of Single): TWaveformPeaks;
var
  N, I, Bin, StartIdx, EndIdx: Integer;
  MinV, MaxV, V: Single;
begin
  SetLength(Result, WAVEFORM_PEAK_COUNT);
  FillChar(Result[0], WAVEFORM_PEAK_COUNT * SizeOf(TWaveformPeak), 0);
  N := Length(Samples);
  if N <= 0 then
    Exit;

  for Bin := 0 to WAVEFORM_PEAK_COUNT - 1 do
  begin
    StartIdx := (Int64(Bin) * N) div WAVEFORM_PEAK_COUNT;
    EndIdx := (Int64(Bin + 1) * N) div WAVEFORM_PEAK_COUNT;
    if EndIdx <= StartIdx then
      EndIdx := Min(N, StartIdx + 1);
    MinV := 0.0;
    MaxV := 0.0;
    for I := StartIdx to EndIdx - 1 do
    begin
      V := Samples[I];
      if V < MinV then MinV := V;
      if V > MaxV then MaxV := V;
    end;
    Result[Bin].MinVal := ShortInt(EnsureRange(Round(MinV * 127.0), -128, 127));
    Result[Bin].MaxVal := ShortInt(EnsureRange(Round(MaxV * 127.0), -128, 127));
  end;
end;

function ReadWavInfoAndPeaks(const FilePath: string;
  DecodeAudioForVector: Boolean): TWavInfo;
var
  FS: TFileStream;
  RiffId, WaveId, ChunkId: array[0..3] of AnsiChar;
  ChunkSize, FmtSize, ByteRate: Cardinal;
  BlockAlign: Word;
  NextPos, FileLen: Int64;
  SubFormat: Word;
  BytesPerSample, FrameSize: Integer;
  TotalFrames, FramesToRead, F: Int64;
  C: Integer;
  RawBuf: TBytes;
  BufPos, Offset: Int64;
  SampleSum, Val: Single;
  I24: Integer;
  I32: LongInt;
  S16: SmallInt;
  F32: Single;
  B0, B1, B2: Byte;
  SampleIdx, StepFrames: Int64;
  PeakAccumMin, PeakAccumMax: array[0..WAVEFORM_PEAK_COUNT - 1] of Single;
  PeakBin: Integer;
  SmplLoopCount: Cardinal;
begin
  FillChar(Result, SizeOf(Result), 0);
  if not FileExists(FilePath) then
    Exit;

  try
    FS := TFileStream.Create(FilePath, fmOpenRead or fmShareDenyNone);
  except
    Exit;
  end;

  try
    FileLen := FS.Size;
    if FileLen < 44 then
      Exit;

    FS.ReadBuffer(RiffId, 4);
    FS.ReadBuffer(ChunkSize, 4);
    FS.ReadBuffer(WaveId, 4);
    if (RiffId <> 'RIFF') or (WaveId <> 'WAVE') then
      Exit;

    while FS.Position + 8 <= FileLen do
    begin
      FS.ReadBuffer(ChunkId, 4);
      FS.ReadBuffer(ChunkSize, 4);
      NextPos := FS.Position + Int64(ChunkSize);
      if (ChunkSize and 1) = 1 then
        Inc(NextPos);
      if NextPos > FileLen then
        NextPos := FileLen;

      if ChunkId = 'fmt ' then
      begin
        FmtSize := ChunkSize;
        if FmtSize >= 16 then
        begin
          FS.ReadBuffer(Result.AudioFormat, 2);
          FS.ReadBuffer(Result.Channels, 2);
          FS.ReadBuffer(Result.SampleRate, 4);
          FS.ReadBuffer(ByteRate, 4);
          FS.ReadBuffer(BlockAlign, 2);
          FS.ReadBuffer(Result.BitsPerSample, 2);
          if (Result.AudioFormat = $FFFE) and (FmtSize >= 40) then
          begin
            FS.Seek(8, soCurrent); // validBits + channelMask
            FS.ReadBuffer(SubFormat, 2);
            Result.AudioFormat := SubFormat;
          end;
        end;
      end
      else if ChunkId = 'data' then
      begin
        Result.DataOffset := FS.Position;
        Result.DataSize := ChunkSize;
        if Result.DataOffset + Result.DataSize > FileLen then
          Result.DataSize := FileLen - Result.DataOffset;
      end
      else if ChunkId = 'smpl' then
      begin
        if ChunkSize >= 36 then
        begin
          FS.Seek(28, soCurrent);
          FS.ReadBuffer(SmplLoopCount, 4);
          if SmplLoopCount > 0 then
            Result.HasSmplLoop := True;
        end;
      end;

      FS.Position := NextPos;
    end;

    if (Result.SampleRate = 0) or (Result.Channels = 0) or (Result.BitsPerSample = 0) or (Result.DataSize = 0) then
      Exit;

    BytesPerSample := Result.BitsPerSample div 8;
    FrameSize := BytesPerSample * Result.Channels;
    if FrameSize <= 0 then
      Exit;

    TotalFrames := Result.DataSize div FrameSize;
    Result.DurationMs := Round((TotalFrames * 1000.0) / Result.SampleRate);
    Result.Valid := (Result.AudioFormat = 1) or (Result.AudioFormat = 3);

    if not Result.Valid or not DecodeAudioForVector then
      Exit;

    // Decode waveform peaks across entire file + mono samples (capped for vector embedding)
    SetLength(Result.WaveformPeaks, WAVEFORM_PEAK_COUNT);
    for PeakBin := 0 to WAVEFORM_PEAK_COUNT - 1 do
    begin
      PeakAccumMin[PeakBin] := 0.0;
      PeakAccumMax[PeakBin] := 0.0;
    end;

    StepFrames := Max(1, TotalFrames div 65536);
    FramesToRead := Min(TotalFrames, MAX_EMBED_SAMPLES);
    SetLength(Result.MonoSamples, FramesToRead);

    // Read in chunks of 4096 frames
    SetLength(RawBuf, 4096 * FrameSize);
    FS.Position := Result.DataOffset;
    F := 0;
    SampleIdx := 0;

    while F < TotalFrames do
    begin
      BufPos := Min(Int64(4096), TotalFrames - F);
      FS.ReadBuffer(RawBuf[0], BufPos * FrameSize);

      Offset := 0;
      while Offset < BufPos * FrameSize do
      begin
        if ((F mod StepFrames) = 0) or (SampleIdx < FramesToRead) then
        begin
          SampleSum := 0.0;
          for C := 0 to Result.Channels - 1 do
          begin
            Val := 0.0;
            if (Result.AudioFormat = 1) and (Result.BitsPerSample = 16) then
            begin
              Move(RawBuf[Offset + C * 2], S16, 2);
              Val := S16 / 32768.0;
            end
            else if (Result.AudioFormat = 1) and (Result.BitsPerSample = 24) then
            begin
              B0 := RawBuf[Offset + C * 3];
              B1 := RawBuf[Offset + C * 3 + 1];
              B2 := RawBuf[Offset + C * 3 + 2];
              I24 := B0 or (B1 shl 8) or (B2 shl 16);
              if (I24 and $800000) <> 0 then
                I24 := I24 or Integer($FF000000);
              Val := I24 / 8388608.0;
            end
            else if (Result.AudioFormat = 1) and (Result.BitsPerSample = 8) then
            begin
              Val := (Integer(RawBuf[Offset + C]) - 128) / 128.0;
            end
            else if (Result.AudioFormat = 1) and (Result.BitsPerSample = 32) then
            begin
              Move(RawBuf[Offset + C * 4], I32, 4);
              Val := I32 / 2147483648.0;
            end
            else if (Result.AudioFormat = 3) and (Result.BitsPerSample = 32) then
            begin
              Move(RawBuf[Offset + C * 4], F32, 4);
              if IsNan(F32) or IsInfinite(F32) then
                Val := 0.0
              else
                Val := EnsureRange(F32, -1.0, 1.0);
            end;
            SampleSum := SampleSum + Val;
          end;

          SampleSum := SampleSum / Result.Channels;
          if SampleIdx < FramesToRead then
          begin
            Result.MonoSamples[SampleIdx] := SampleSum;
            Inc(SampleIdx);
          end;

          PeakBin := Min(WAVEFORM_PEAK_COUNT - 1, Integer((F * WAVEFORM_PEAK_COUNT) div TotalFrames));
          if SampleSum < PeakAccumMin[PeakBin] then PeakAccumMin[PeakBin] := SampleSum;
          if SampleSum > PeakAccumMax[PeakBin] then PeakAccumMax[PeakBin] := SampleSum;
        end;

        Inc(F);
        Inc(Offset, FrameSize);
      end;
    end;

    if SampleIdx < Length(Result.MonoSamples) then
      SetLength(Result.MonoSamples, SampleIdx);

    for PeakBin := 0 to WAVEFORM_PEAK_COUNT - 1 do
    begin
      Result.WaveformPeaks[PeakBin].MinVal := ShortInt(EnsureRange(Round(PeakAccumMin[PeakBin] * 127.0), -128, 127));
      Result.WaveformPeaks[PeakBin].MaxVal := ShortInt(EnsureRange(Round(PeakAccumMax[PeakBin] * 127.0), -128, 127));
    end;
  finally
    FS.Free;
  end;
end;

end.
