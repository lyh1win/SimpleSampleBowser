unit uAudioEngine;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, DynLibs, Math, uTypes, uWavReader
  {$IFDEF WINDOWS}, Windows, MMSystem{$ENDIF};

type
  TAudioBackendKind = (abBuiltin, abBASS);

  IAudioEngine = interface
    ['{D1E9A3F4-52B1-4F90-9A1C-8A74C1B2D001}']
    function LoadFile(const FilePath: string): Boolean;
    function LoadWavFromMemory(const FilePath: string; const Info: TWavInfo;
      const PcmBytes: TBytes): Boolean;
    procedure Play;
    procedure Pause;
    procedure Stop;
    function IsPlaying: Boolean;
    function IsPaused: Boolean;
    function GetDurationMs: Integer;
    function GetPositionMs: Integer;
    procedure SetPositionMs(PosMs: Integer);
    function GetVolume: Single;
    procedure SetVolume(Vol: Single);
    function GetLooping: Boolean;
    procedure SetLooping(ALoop: Boolean);
    function GetPlaybackRate: Single;
    procedure SetPlaybackRate(Rate: Single);
    function GetBackendKind: TAudioBackendKind;
    function GetBackendName: string;
    procedure Tick; // called periodically by UI timer for looping/position updates
  end;

  {$IFNDEF WINDOWS}
  TPulsePlayThread = class(TThread)
  private
    FPcmS16: array of SmallInt;
    FSampleRate: Cardinal;
    FChannels: Word;
    FDurationMs: Integer;
    FStartFrame: Int64;
    FCurFrame: Int64;
    FVolume: Single;
    FLooping: Boolean;
    FRate: Single;
    FPaused: Boolean;
    FCompleted: Boolean;
    FPaLib: TLibHandle;
    FPaHandle: Pointer;
  protected
    procedure Execute; override;
  public
    constructor Create(APaLib: TLibHandle; const APcmData: TBytes;
      AAudioFormat, ABitsPerSample, AChannels: Word; ASampleRate: Cardinal;
      ADurationMs: Integer; AStartMs: Integer; AVolume: Single;
      ALooping: Boolean; ARate: Single);
    destructor Destroy; override;
    function CurrentPosMs: Integer;
    property Paused: Boolean read FPaused write FPaused;
    property Completed: Boolean read FCompleted;
    property Volume: Single read FVolume write FVolume;
    property Looping: Boolean read FLooping write FLooping;
  end;
  {$ENDIF}

  { Built-in WAV (WinMM on Windows / PulseAudio Simple on Linux) + optional BASS dynamic backend }
  THybridAudioEngine = class(TInterfacedObject, IAudioEngine)
  private
    FFilePath: string;
    FDurationMs: Integer;
    FVolume: Single;
    FLooping: Boolean;
    FPlaybackRate: Single;
    FPlaying: Boolean;
    FPaused: Boolean;

    // Built-in WAV state
    FPcmData: TBytes;
    FWavAudioFormat: Word;
    FSampleRate: Cardinal;
    FChannels: Word;
    FBitsPerSample: Word;
    FBlockAlign: Word;
    FPlayStartMs: Integer;
    {$IFDEF WINDOWS}
    FWaveOut: HWAVEOUT;
    FWaveHdr: TWaveHdr;
    FWaveFormat: TWaveFormatEx;
    {$ELSE}
    FPaLib: TLibHandle;
    FPaThread: TPulsePlayThread;
    {$ENDIF}

    // BASS dynamic state
    FBassLib: TLibHandle;
    FBassChannel: Cardinal;
    FBassAvailable: Boolean;
    FUseBassForCurrent: Boolean;
    FBassOrigFreq: Single;

    procedure TryInitBass(const BassDllPath: string);
    procedure CloseBuiltinOut;
    function LoadWavBuiltin(const FilePath: string): Boolean;
    procedure StartBuiltinFromMs(StartMs: Integer);
    function GetBuiltinPositionMs: Integer;
    procedure ApplyBuiltinVolume;
  public
    constructor Create(const BassDllPath: string = '';
      const PreferredBackend: string = 'auto');
    destructor Destroy; override;

    function LoadFile(const FilePath: string): Boolean;
    function LoadWavFromMemory(const FilePath: string; const Info: TWavInfo;
      const PcmBytes: TBytes): Boolean;
    procedure Play;
    procedure Pause;
    procedure Stop;
    function IsPlaying: Boolean;
    function IsPaused: Boolean;
    function GetDurationMs: Integer;
    function GetPositionMs: Integer;
    procedure SetPositionMs(PosMs: Integer);
    function GetVolume: Single;
    procedure SetVolume(Vol: Single);
    function GetLooping: Boolean;
    procedure SetLooping(ALoop: Boolean);
    function GetPlaybackRate: Single;
    procedure SetPlaybackRate(Rate: Single);
    function GetBackendKind: TAudioBackendKind;
    function GetBackendName: string;
    procedure Tick;
  end;

function IsBassLibraryPresent(const BassDllPath: string = ''): Boolean;
function BuiltinAudioBackendName: string;

implementation

const
  BASS_SAMPLE_LOOP = 4;
  BASS_UNICODE     = $80000000;
  BASS_ATTRIB_FREQ = 1;
  BASS_ATTRIB_VOL  = 2;
  BASS_POS_BYTE    = 0;
  BASS_ACTIVE_STOPPED = 0;
  BASS_ACTIVE_PLAYING = 1;
  BASS_ACTIVE_PAUSED  = 3;

type
  {$IFDEF WINDOWS}
  TBASS_Init = function(device: Integer; freq, flags: Cardinal; win: HWND; clsid: Pointer): LongBool; stdcall;
  TBASS_Free = function: LongBool; stdcall;
  TBASS_StreamCreateFile = function(mem: LongBool; f: Pointer; offset, length: QWord; flags: Cardinal): Cardinal; stdcall;
  TBASS_StreamFree = function(handle: Cardinal): LongBool; stdcall;
  TBASS_ChannelPlay = function(handle: Cardinal; restart: LongBool): LongBool; stdcall;
  TBASS_ChannelPause = function(handle: Cardinal): LongBool; stdcall;
  TBASS_ChannelStop = function(handle: Cardinal): LongBool; stdcall;
  TBASS_ChannelIsActive = function(handle: Cardinal): Cardinal; stdcall;
  TBASS_ChannelGetLength = function(handle, mode: Cardinal): QWord; stdcall;
  TBASS_ChannelBytes2Seconds = function(handle: Cardinal; pos: QWord): Double; stdcall;
  TBASS_ChannelSeconds2Bytes = function(handle: Cardinal; pos: Double): QWord; stdcall;
  TBASS_ChannelGetPosition = function(handle, mode: Cardinal): QWord; stdcall;
  TBASS_ChannelSetPosition = function(handle: Cardinal; pos: QWord; mode: Cardinal): LongBool; stdcall;
  TBASS_ChannelSetAttribute = function(handle, attrib: Cardinal; value: Single): LongBool; stdcall;
  TBASS_ChannelGetAttribute = function(handle, attrib: Cardinal; var value: Single): LongBool; stdcall;
  TBASS_ChannelFlags = function(handle, flags, mask: Cardinal): Cardinal; stdcall;
  {$ELSE}
  TBASS_Init = function(device: Integer; freq, flags: Cardinal; win: Pointer; clsid: Pointer): LongBool; cdecl;
  TBASS_Free = function: LongBool; cdecl;
  TBASS_StreamCreateFile = function(mem: LongBool; f: Pointer; offset, length: QWord; flags: Cardinal): Cardinal; cdecl;
  TBASS_StreamFree = function(handle: Cardinal): LongBool; cdecl;
  TBASS_ChannelPlay = function(handle: Cardinal; restart: LongBool): LongBool; cdecl;
  TBASS_ChannelPause = function(handle: Cardinal): LongBool; cdecl;
  TBASS_ChannelStop = function(handle: Cardinal): LongBool; cdecl;
  TBASS_ChannelIsActive = function(handle: Cardinal): Cardinal; cdecl;
  TBASS_ChannelGetLength = function(handle, mode: Cardinal): QWord; cdecl;
  TBASS_ChannelBytes2Seconds = function(handle: Cardinal; pos: QWord): Double; cdecl;
  TBASS_ChannelSeconds2Bytes = function(handle: Cardinal; pos: Double): QWord; cdecl;
  TBASS_ChannelGetPosition = function(handle, mode: Cardinal): QWord; cdecl;
  TBASS_ChannelSetPosition = function(handle: Cardinal; pos: QWord; mode: Cardinal): LongBool; cdecl;
  TBASS_ChannelSetAttribute = function(handle, attrib: Cardinal; value: Single): LongBool; cdecl;
  TBASS_ChannelGetAttribute = function(handle, attrib: Cardinal; var value: Single): LongBool; cdecl;
  TBASS_ChannelFlags = function(handle, flags, mask: Cardinal): Cardinal; cdecl;

  TPaSampleSpec = packed record
    format: Integer;
    rate: Cardinal;
    channels: Byte;
    _pad: array[0..2] of Byte;
  end;
  PPaSampleSpec = ^TPaSampleSpec;

  Tpa_simple_new = function(server, name: PAnsiChar; dir: Integer; dev, stream_name: PAnsiChar;
    ss: PPaSampleSpec; map, attr: Pointer; error: PInteger): Pointer; cdecl;
  Tpa_simple_write = function(s: Pointer; data: Pointer; bytes: SizeUInt; error: PInteger): Integer; cdecl;
  Tpa_simple_drain = function(s: Pointer; error: PInteger): Integer; cdecl;
  Tpa_simple_free = procedure(s: Pointer); cdecl;
  {$ENDIF}

var
  BASS_Init: TBASS_Init = nil;
  BASS_Free: TBASS_Free = nil;
  BASS_StreamCreateFile: TBASS_StreamCreateFile = nil;
  BASS_StreamFree: TBASS_StreamFree = nil;
  BASS_ChannelPlay: TBASS_ChannelPlay = nil;
  BASS_ChannelPause: TBASS_ChannelPause = nil;
  BASS_ChannelStop: TBASS_ChannelStop = nil;
  BASS_ChannelIsActive: TBASS_ChannelIsActive = nil;
  BASS_ChannelGetLength: TBASS_ChannelGetLength = nil;
  BASS_ChannelBytes2Seconds: TBASS_ChannelBytes2Seconds = nil;
  BASS_ChannelSeconds2Bytes: TBASS_ChannelSeconds2Bytes = nil;
  BASS_ChannelGetPosition: TBASS_ChannelGetPosition = nil;
  BASS_ChannelSetPosition: TBASS_ChannelSetPosition = nil;
  BASS_ChannelSetAttribute: TBASS_ChannelSetAttribute = nil;
  BASS_ChannelGetAttribute: TBASS_ChannelGetAttribute = nil;
  BASS_ChannelFlags: TBASS_ChannelFlags = nil;

{$IFNDEF WINDOWS}
var
  pa_simple_new: Tpa_simple_new = nil;
  pa_simple_write: Tpa_simple_write = nil;
  pa_simple_drain: Tpa_simple_drain = nil;
  pa_simple_free: Tpa_simple_free = nil;

constructor TPulsePlayThread.Create(APaLib: TLibHandle; const APcmData: TBytes;
  AAudioFormat, ABitsPerSample, AChannels: Word; ASampleRate: Cardinal;
  ADurationMs: Integer; AStartMs: Integer; AVolume: Single;
  ALooping: Boolean; ARate: Single);
var
  BytesPerSample, FrameSize, TotalFrames, F, C: Integer;
  Offset: SizeInt;
  S16: SmallInt;
  I32: LongInt;
  I24: Integer;
  F32: Single;
  B0, B1, B2: Byte;
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FPaLib := APaLib;
  FPaHandle := nil;
  FSampleRate := Max(8000, Round(ASampleRate * EnsureRange(ARate, 0.25, 4.0)));
  FChannels := Max(1, AChannels);
  FDurationMs := ADurationMs;
  FVolume := EnsureRange(AVolume, 0.0, 1.0);
  FLooping := ALooping;
  FRate := ARate;
  FPaused := False;
  FCompleted := False;

  BytesPerSample := Max(1, ABitsPerSample div 8);
  FrameSize := BytesPerSample * FChannels;
  TotalFrames := Length(APcmData) div FrameSize;
  FStartFrame := EnsureRange((Int64(AStartMs) * ASampleRate) div 1000, 0, Max(0, TotalFrames - 1));
  FCurFrame := FStartFrame;

  SetLength(FPcmS16, TotalFrames * FChannels);
  for F := 0 to TotalFrames - 1 do
  begin
    for C := 0 to FChannels - 1 do
    begin
      Offset := SizeInt(F) * FrameSize + C * BytesPerSample;
      S16 := 0;
      if (AAudioFormat = 1) and (ABitsPerSample = 16) then
      begin
        Move(APcmData[Offset], S16, 2);
      end
      else if (AAudioFormat = 1) and (ABitsPerSample = 8) then
      begin
        S16 := SmallInt((Integer(APcmData[Offset]) - 128) * 256);
      end
      else if (AAudioFormat = 1) and (ABitsPerSample = 24) then
      begin
        B0 := APcmData[Offset];
        B1 := APcmData[Offset + 1];
        B2 := APcmData[Offset + 2];
        I24 := B0 or (B1 shl 8) or (B2 shl 16);
        if (I24 and $800000) <> 0 then
          I24 := I24 or Integer($FF000000);
        S16 := SmallInt(I24 shr 8);
      end
      else if (AAudioFormat = 1) and (ABitsPerSample = 32) then
      begin
        Move(APcmData[Offset], I32, 4);
        S16 := SmallInt(I32 shr 16);
      end
      else if (AAudioFormat = 3) and (ABitsPerSample = 32) then
      begin
        Move(APcmData[Offset], F32, 4);
        S16 := SmallInt(EnsureRange(Round(F32 * 32767.0), -32768, 32767));
      end;
      FPcmS16[F * FChannels + C] := S16;
    end;
  end;
end;

destructor TPulsePlayThread.Destroy;
begin
  inherited Destroy;
end;

function TPulsePlayThread.CurrentPosMs: Integer;
var
  TotalFrames: Int64;
begin
  TotalFrames := Length(FPcmS16) div Max(1, FChannels);
  if TotalFrames <= 0 then
  begin
    Result := 0;
    Exit;
  end;
  Result := Round((FCurFrame * 1.0 / TotalFrames) * FDurationMs);
end;

procedure TPulsePlayThread.Execute;
const
  PA_SAMPLE_S16LE = 3;
  PA_STREAM_PLAYBACK = 1;
  CHUNK_FRAMES = 1024;
var
  Spec: TPaSampleSpec;
  Err, I, TotalFrames, FramesLeft, ToWrite: Integer;
  Buf: array of SmallInt;
  V: Single;
begin
  if (FPaLib = NilHandle) or not Assigned(pa_simple_new) then
  begin
    FCompleted := True;
    Exit;
  end;

  FillChar(Spec, SizeOf(Spec), 0);
  Spec.format := PA_SAMPLE_S16LE;
  Spec.rate := FSampleRate;
  Spec.channels := Byte(FChannels);

  Err := 0;
  FPaHandle := pa_simple_new(nil, 'Simple Sample Browser', PA_STREAM_PLAYBACK, nil,
    'Sample Preview', @Spec, nil, nil, @Err);
  if FPaHandle = nil then
  begin
    FCompleted := True;
    Exit;
  end;

  try
    TotalFrames := Length(FPcmS16) div Max(1, FChannels);
    SetLength(Buf, CHUNK_FRAMES * FChannels);
    FCurFrame := FStartFrame;

    while not Terminated do
    begin
      if FPaused then
      begin
        Sleep(20);
        Continue;
      end;

      FramesLeft := TotalFrames - Integer(FCurFrame);
      if FramesLeft <= 0 then
      begin
        if FLooping then
        begin
          FCurFrame := 0;
          Continue;
        end
        else
          Break;
      end;

      ToWrite := Min(CHUNK_FRAMES, FramesLeft);
      V := FVolume;
      for I := 0 to ToWrite * FChannels - 1 do
        Buf[I] := SmallInt(EnsureRange(Round(FPcmS16[FCurFrame * FChannels + I] * V), -32768, 32767));

      if pa_simple_write(FPaHandle, @Buf[0], SizeUInt(ToWrite * FChannels * SizeOf(SmallInt)), @Err) < 0 then
        Break;
      Inc(FCurFrame, ToWrite);
    end;

    if not Terminated then
      pa_simple_drain(FPaHandle, @Err);
  finally
    pa_simple_free(FPaHandle);
    FPaHandle := nil;
    FCompleted := True;
  end;
end;
{$ENDIF}

function IsBassLibraryPresent(const BassDllPath: string): Boolean;
var
  Path, DefaultName: string;
begin
  {$IFDEF WINDOWS}
  DefaultName := 'bass.dll';
  {$ELSE}
  DefaultName := 'libbass.so';
  {$ENDIF}
  Path := Trim(BassDllPath);
  if (Path = '') or not FileExists(Path) then
    Path := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) + DefaultName;
  Result := FileExists(Path);
end;

function BuiltinAudioBackendName: string;
begin
  {$IFDEF WINDOWS}
  Result := 'Built-in WinMM (WAV)';
  {$ELSE}
  Result := 'Built-in PulseAudio/PipeWire (WAV)';
  {$ENDIF}
end;

constructor THybridAudioEngine.Create(const BassDllPath: string;
  const PreferredBackend: string);
begin
  inherited Create;
  FVolume := 0.85;
  FLooping := False;
  FPlaybackRate := 1.0;
  FPlaying := False;
  FPaused := False;
  FBassLib := NilHandle;
  FBassChannel := 0;
  FBassAvailable := False;
  FUseBassForCurrent := False;
  FBassOrigFreq := 44100.0;
  {$IFDEF WINDOWS}
  FWaveOut := 0;
  {$ELSE}
  FPaThread := nil;
  FPaLib := DynLibs.LoadLibrary('libpulse-simple.so.0');
  if FPaLib <> NilHandle then
  begin
    Pointer(pa_simple_new) := GetProcedureAddress(FPaLib, 'pa_simple_new');
    Pointer(pa_simple_write) := GetProcedureAddress(FPaLib, 'pa_simple_write');
    Pointer(pa_simple_drain) := GetProcedureAddress(FPaLib, 'pa_simple_drain');
    Pointer(pa_simple_free) := GetProcedureAddress(FPaLib, 'pa_simple_free');
  end;
  {$ENDIF}
  if LowerCase(Trim(PreferredBackend)) <> 'builtin' then
    TryInitBass(BassDllPath);
end;

destructor THybridAudioEngine.Destroy;
begin
  Stop;
  CloseBuiltinOut;
  if FBassAvailable and Assigned(BASS_Free) then
    BASS_Free();
  if FBassLib <> NilHandle then
    UnloadLibrary(FBassLib);
  {$IFNDEF WINDOWS}
  if FPaLib <> NilHandle then
    UnloadLibrary(FPaLib);
  {$ENDIF}
  inherited Destroy;
end;

procedure THybridAudioEngine.TryInitBass(const BassDllPath: string);
var
  Path, DefaultName: string;
begin
  {$IFDEF WINDOWS}
  DefaultName := 'bass.dll';
  {$ELSE}
  DefaultName := 'libbass.so';
  {$ENDIF}

  Path := Trim(BassDllPath);
  if (Path = '') or not FileExists(Path) then
    Path := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) + DefaultName;
  if not FileExists(Path) then
    Exit;

  FBassLib := DynLibs.LoadLibrary(Path);
  if FBassLib = NilHandle then
    Exit;

  Pointer(BASS_Init) := GetProcedureAddress(FBassLib, 'BASS_Init');
  Pointer(BASS_Free) := GetProcedureAddress(FBassLib, 'BASS_Free');
  Pointer(BASS_StreamCreateFile) := GetProcedureAddress(FBassLib, 'BASS_StreamCreateFile');
  Pointer(BASS_StreamFree) := GetProcedureAddress(FBassLib, 'BASS_StreamFree');
  Pointer(BASS_ChannelPlay) := GetProcedureAddress(FBassLib, 'BASS_ChannelPlay');
  Pointer(BASS_ChannelPause) := GetProcedureAddress(FBassLib, 'BASS_ChannelPause');
  Pointer(BASS_ChannelStop) := GetProcedureAddress(FBassLib, 'BASS_ChannelStop');
  Pointer(BASS_ChannelIsActive) := GetProcedureAddress(FBassLib, 'BASS_ChannelIsActive');
  Pointer(BASS_ChannelGetLength) := GetProcedureAddress(FBassLib, 'BASS_ChannelGetLength');
  Pointer(BASS_ChannelBytes2Seconds) := GetProcedureAddress(FBassLib, 'BASS_ChannelBytes2Seconds');
  Pointer(BASS_ChannelSeconds2Bytes) := GetProcedureAddress(FBassLib, 'BASS_ChannelSeconds2Bytes');
  Pointer(BASS_ChannelGetPosition) := GetProcedureAddress(FBassLib, 'BASS_ChannelGetPosition');
  Pointer(BASS_ChannelSetPosition) := GetProcedureAddress(FBassLib, 'BASS_ChannelSetPosition');
  Pointer(BASS_ChannelSetAttribute) := GetProcedureAddress(FBassLib, 'BASS_ChannelSetAttribute');
  Pointer(BASS_ChannelGetAttribute) := GetProcedureAddress(FBassLib, 'BASS_ChannelGetAttribute');
  Pointer(BASS_ChannelFlags) := GetProcedureAddress(FBassLib, 'BASS_ChannelFlags');

  if Assigned(BASS_Init) and Assigned(BASS_StreamCreateFile) and Assigned(BASS_ChannelPlay) then
  begin
    {$IFDEF WINDOWS}
    if BASS_Init(-1, 44100, 0, 0, nil) then
      FBassAvailable := True;
    {$ELSE}
    if BASS_Init(-1, 44100, 0, nil, nil) then
      FBassAvailable := True;
    {$ENDIF}
  end;
end;

procedure THybridAudioEngine.CloseBuiltinOut;
begin
  {$IFDEF WINDOWS}
  if FWaveOut <> 0 then
  begin
    waveOutReset(FWaveOut);
    if (FWaveHdr.dwFlags and WHDR_PREPARED) <> 0 then
      waveOutUnprepareHeader(FWaveOut, @FWaveHdr, SizeOf(FWaveHdr));
    waveOutClose(FWaveOut);
    FWaveOut := 0;
  end;
  FillChar(FWaveHdr, SizeOf(FWaveHdr), 0);
  {$ELSE}
  if FPaThread <> nil then
  begin
    FPaThread.Terminate;
    FPaThread.WaitFor;
    FreeAndNil(FPaThread);
  end;
  {$ENDIF}
end;

function THybridAudioEngine.LoadWavBuiltin(const FilePath: string): Boolean;
var
  Info: TWavInfo;
  FS: TFileStream;
begin
  Result := False;
  Info := ReadWavInfoAndPeaks(FilePath, False);
  if not Info.Valid then
    Exit;

  FS := TFileStream.Create(FilePath, fmOpenRead or fmShareDenyNone);
  try
    SetLength(FPcmData, Info.DataSize);
    if Info.DataSize > 0 then
    begin
      FS.Position := Info.DataOffset;
      FS.ReadBuffer(FPcmData[0], Info.DataSize);
    end;
  finally
    FS.Free;
  end;

  FWavAudioFormat := Info.AudioFormat;
  FSampleRate := Info.SampleRate;
  FChannels := Info.Channels;
  FBitsPerSample := Info.BitsPerSample;
  FBlockAlign := FChannels * (FBitsPerSample div 8);
  FDurationMs := Info.DurationMs;

  {$IFDEF WINDOWS}
  FillChar(FWaveFormat, SizeOf(FWaveFormat), 0);
  if Info.AudioFormat = 3 then
    FWaveFormat.wFormatTag := 3 // WAVE_FORMAT_IEEE_FLOAT
  else
    FWaveFormat.wFormatTag := WAVE_FORMAT_PCM;
  FWaveFormat.nChannels := FChannels;
  FWaveFormat.nSamplesPerSec := FSampleRate;
  FWaveFormat.wBitsPerSample := FBitsPerSample;
  FWaveFormat.nBlockAlign := FBlockAlign;
  FWaveFormat.nAvgBytesPerSec := FSampleRate * FBlockAlign;
  FWaveFormat.cbSize := 0;
  {$ENDIF}

  FPlayStartMs := 0;
  Result := True;
end;

procedure THybridAudioEngine.ApplyBuiltinVolume;
{$IFDEF WINDOWS}
var
  V16: Word;
  VolDWord: DWORD;
begin
  if FWaveOut = 0 then Exit;
  V16 := Round(EnsureRange(FVolume, 0.0, 1.0) * 65535.0);
  VolDWord := V16 or (DWORD(V16) shl 16);
  waveOutSetVolume(FWaveOut, VolDWord);
end;
{$ELSE}
begin
  if FPaThread <> nil then
    FPaThread.Volume := FVolume;
end;
{$ENDIF}

procedure THybridAudioEngine.StartBuiltinFromMs(StartMs: Integer);
{$IFDEF WINDOWS}
var
  ByteOffset, RemBytes: Int64;
  EffectiveRate: Cardinal;
  Fmt: TWaveFormatEx;
begin
  CloseBuiltinOut;
  if Length(FPcmData) = 0 then Exit;

  StartMs := EnsureRange(StartMs, 0, Max(0, FDurationMs - 1));
  ByteOffset := (Int64(StartMs) * FSampleRate div 1000) * FBlockAlign;
  if ByteOffset >= Length(FPcmData) then
    ByteOffset := 0;
  RemBytes := Length(FPcmData) - ByteOffset;
  if RemBytes <= 0 then Exit;

  Fmt := FWaveFormat;
  EffectiveRate := Round(FSampleRate * EnsureRange(FPlaybackRate, 0.25, 4.0));
  Fmt.nSamplesPerSec := EffectiveRate;
  Fmt.nAvgBytesPerSec := EffectiveRate * FBlockAlign;

  if waveOutOpen(@FWaveOut, WAVE_MAPPER, @Fmt, 0, 0, CALLBACK_NULL) <> MMSYSERR_NOERROR then
  begin
    FWaveOut := 0;
    Exit;
  end;

  ApplyBuiltinVolume;
  FillChar(FWaveHdr, SizeOf(FWaveHdr), 0);
  FWaveHdr.lpData := @FPcmData[ByteOffset];
  FWaveHdr.dwBufferLength := DWORD(RemBytes);
  FWaveHdr.dwFlags := 0;
  if FLooping then
  begin
    FWaveHdr.dwFlags := WHDR_BEGINLOOP or WHDR_ENDLOOP;
    FWaveHdr.dwLoops := $7FFFFFFF;
  end;

  if waveOutPrepareHeader(FWaveOut, @FWaveHdr, SizeOf(FWaveHdr)) = MMSYSERR_NOERROR then
  begin
    FPlayStartMs := StartMs;
    waveOutWrite(FWaveOut, @FWaveHdr, SizeOf(FWaveHdr));
    FPlaying := True;
    FPaused := False;
  end
  else
    CloseBuiltinOut;
end;
{$ELSE}
begin
  CloseBuiltinOut;
  if Length(FPcmData) = 0 then Exit;
  StartMs := EnsureRange(StartMs, 0, Max(0, FDurationMs - 1));
  FPlayStartMs := StartMs;
  FPaThread := TPulsePlayThread.Create(FPaLib, FPcmData, FWavAudioFormat,
    FBitsPerSample, FChannels, FSampleRate, FDurationMs, StartMs, FVolume,
    FLooping, FPlaybackRate);
  FPaThread.Start;
  FPlaying := True;
  FPaused := False;
end;
{$ENDIF}

function THybridAudioEngine.GetBuiltinPositionMs: Integer;
{$IFDEF WINDOWS}
var
  MMT: TMMTime;
  PlayedSamples: Int64;
begin
  Result := FPlayStartMs;
  if (FWaveOut = 0) or (FSampleRate = 0) then Exit;

  FillChar(MMT, SizeOf(MMT), 0);
  MMT.wType := TIME_SAMPLES;
  if waveOutGetPosition(FWaveOut, @MMT, SizeOf(MMT)) = MMSYSERR_NOERROR then
  begin
    PlayedSamples := MMT.sample;
    Result := FPlayStartMs + Round((PlayedSamples * 1000.0) / FSampleRate);
    if (FDurationMs > 0) and FLooping then
      Result := Result mod FDurationMs
    else if Result > FDurationMs then
      Result := FDurationMs;
  end;
end;
{$ELSE}
begin
  if FPaThread <> nil then
    Result := FPaThread.CurrentPosMs
  else
    Result := FPlayStartMs;
end;
{$ENDIF}

function THybridAudioEngine.LoadWavFromMemory(const FilePath: string;
  const Info: TWavInfo; const PcmBytes: TBytes): Boolean;
begin
  Result := False;
  Stop;
  CloseBuiltinOut;
  if FBassChannel <> 0 then
  begin
    BASS_StreamFree(FBassChannel);
    FBassChannel := 0;
  end;

  FFilePath := FilePath;
  FUseBassForCurrent := False;
  if (not Info.Valid) or (Length(PcmBytes) = 0) then
  begin
    SetLength(FPcmData, 0);
    FDurationMs := 0;
    Exit;
  end;

  FPcmData := PcmBytes;
  FWavAudioFormat := Info.AudioFormat;
  FSampleRate := Info.SampleRate;
  FChannels := Info.Channels;
  FBitsPerSample := Info.BitsPerSample;
  FBlockAlign := FChannels * (FBitsPerSample div 8);
  FDurationMs := Info.DurationMs;

  {$IFDEF WINDOWS}
  FillChar(FWaveFormat, SizeOf(FWaveFormat), 0);
  if Info.AudioFormat = 3 then
    FWaveFormat.wFormatTag := 3
  else
    FWaveFormat.wFormatTag := WAVE_FORMAT_PCM;
  FWaveFormat.nChannels := FChannels;
  FWaveFormat.nSamplesPerSec := FSampleRate;
  FWaveFormat.wBitsPerSample := FBitsPerSample;
  FWaveFormat.nBlockAlign := FBlockAlign;
  FWaveFormat.nAvgBytesPerSec := FSampleRate * FBlockAlign;
  FWaveFormat.cbSize := 0;
  {$ENDIF}

  FPlayStartMs := 0;
  Result := True;
end;

function THybridAudioEngine.LoadFile(const FilePath: string): Boolean;
var
  LenBytes: QWord;
  Sec: Double;
  Flags: Cardinal;
  {$IFDEF WINDOWS}
  WPath: UnicodeString;
  {$ENDIF}
begin
  Result := False;
  Stop;
  CloseBuiltinOut;
  SetLength(FPcmData, 0);
  if FBassChannel <> 0 then
  begin
    BASS_StreamFree(FBassChannel);
    FBassChannel := 0;
  end;

  FFilePath := FilePath;
  FDurationMs := 0;
  FUseBassForCurrent := False;

  if not FileExists(FilePath) then
    Exit;

  if FBassAvailable then
  begin
    Flags := 0;
    if FLooping then Flags := Flags or BASS_SAMPLE_LOOP;
    {$IFDEF WINDOWS}
    Flags := Flags or BASS_UNICODE;
    WPath := UnicodeString(FilePath);
    FBassChannel := BASS_StreamCreateFile(False, PWideChar(WPath), 0, 0, Flags);
    {$ELSE}
    FBassChannel := BASS_StreamCreateFile(False, PAnsiChar(FilePath), 0, 0, Flags);
    {$ENDIF}
    if FBassChannel <> 0 then
    begin
      FUseBassForCurrent := True;
      LenBytes := BASS_ChannelGetLength(FBassChannel, BASS_POS_BYTE);
      Sec := BASS_ChannelBytes2Seconds(FBassChannel, LenBytes);
      FDurationMs := Round(Sec * 1000.0);
      BASS_ChannelGetAttribute(FBassChannel, BASS_ATTRIB_FREQ, FBassOrigFreq);
      BASS_ChannelSetAttribute(FBassChannel, BASS_ATTRIB_VOL, FVolume);
      BASS_ChannelSetAttribute(FBassChannel, BASS_ATTRIB_FREQ, FBassOrigFreq * FPlaybackRate);
      Result := True;
      Exit;
    end;
  end;

  if SameText(ExtractFileExt(FilePath), '.wav') then
    Result := LoadWavBuiltin(FilePath);
end;

procedure THybridAudioEngine.Play;
begin
  if FFilePath = '' then Exit;
  if FUseBassForCurrent and (FBassChannel <> 0) then
  begin
    BASS_ChannelPlay(FBassChannel, False);
    FPlaying := True;
    FPaused := False;
  end
  else
  begin
    {$IFDEF WINDOWS}
    if FPaused and (FWaveOut <> 0) then
    begin
      waveOutRestart(FWaveOut);
      FPlaying := True;
      FPaused := False;
    end
    else
      StartBuiltinFromMs(FPlayStartMs);
    {$ELSE}
    if FPaused and (FPaThread <> nil) and (not FPaThread.Completed) then
    begin
      FPaThread.Paused := False;
      FPlaying := True;
      FPaused := False;
    end
    else
      StartBuiltinFromMs(FPlayStartMs);
    {$ENDIF}
  end;
end;

procedure THybridAudioEngine.Pause;
begin
  if not FPlaying then Exit;
  if FUseBassForCurrent and (FBassChannel <> 0) then
  begin
    BASS_ChannelPause(FBassChannel);
    FPlaying := False;
    FPaused := True;
  end
  else
  begin
    {$IFDEF WINDOWS}
    if FWaveOut <> 0 then
    begin
      waveOutPause(FWaveOut);
      FPlaying := False;
      FPaused := True;
    end;
    {$ELSE}
    if FPaThread <> nil then
    begin
      FPaThread.Paused := True;
      FPlaying := False;
      FPaused := True;
    end;
    {$ENDIF}
  end;
end;

procedure THybridAudioEngine.Stop;
begin
  FPlaying := False;
  FPaused := False;
  FPlayStartMs := 0;
  if FUseBassForCurrent and (FBassChannel <> 0) then
  begin
    BASS_ChannelStop(FBassChannel);
    BASS_ChannelSetPosition(FBassChannel, 0, BASS_POS_BYTE);
  end
  else
    CloseBuiltinOut;
end;

function THybridAudioEngine.IsPlaying: Boolean;
begin
  if FUseBassForCurrent and (FBassChannel <> 0) then
    Result := BASS_ChannelIsActive(FBassChannel) = BASS_ACTIVE_PLAYING
  else
    Result := FPlaying;
end;

function THybridAudioEngine.IsPaused: Boolean;
begin
  if FUseBassForCurrent and (FBassChannel <> 0) then
    Result := BASS_ChannelIsActive(FBassChannel) = BASS_ACTIVE_PAUSED
  else
    Result := FPaused;
end;

function THybridAudioEngine.GetDurationMs: Integer;
begin
  Result := FDurationMs;
end;

function THybridAudioEngine.GetPositionMs: Integer;
var
  PosBytes: QWord;
begin
  if FUseBassForCurrent and (FBassChannel <> 0) then
  begin
    PosBytes := BASS_ChannelGetPosition(FBassChannel, BASS_POS_BYTE);
    Result := Round(BASS_ChannelBytes2Seconds(FBassChannel, PosBytes) * 1000.0);
  end
  else
    Result := GetBuiltinPositionMs;
end;

procedure THybridAudioEngine.SetPositionMs(PosMs: Integer);
var
  PosBytes: QWord;
  WasPlaying: Boolean;
begin
  PosMs := EnsureRange(PosMs, 0, Max(0, FDurationMs));
  if FUseBassForCurrent and (FBassChannel <> 0) then
  begin
    PosBytes := BASS_ChannelSeconds2Bytes(FBassChannel, PosMs / 1000.0);
    BASS_ChannelSetPosition(FBassChannel, PosBytes, BASS_POS_BYTE);
  end
  else
  begin
    WasPlaying := FPlaying;
    FPlayStartMs := PosMs;
    if WasPlaying then
      StartBuiltinFromMs(PosMs)
    else
      CloseBuiltinOut;
  end;
end;

function THybridAudioEngine.GetVolume: Single;
begin
  Result := FVolume;
end;

procedure THybridAudioEngine.SetVolume(Vol: Single);
begin
  FVolume := EnsureRange(Vol, 0.0, 1.0);
  if FUseBassForCurrent and (FBassChannel <> 0) then
    BASS_ChannelSetAttribute(FBassChannel, BASS_ATTRIB_VOL, FVolume)
  else
    ApplyBuiltinVolume;
end;

function THybridAudioEngine.GetLooping: Boolean;
begin
  Result := FLooping;
end;

procedure THybridAudioEngine.SetLooping(ALoop: Boolean);
var
  CurPos: Integer;
begin
  FLooping := ALoop;
  if FUseBassForCurrent and (FBassChannel <> 0) then
  begin
    if ALoop then
      BASS_ChannelFlags(FBassChannel, BASS_SAMPLE_LOOP, BASS_SAMPLE_LOOP)
    else
      BASS_ChannelFlags(FBassChannel, 0, BASS_SAMPLE_LOOP);
  end
  {$IFDEF WINDOWS}
  else if FPlaying then
  begin
    CurPos := GetBuiltinPositionMs;
    StartBuiltinFromMs(CurPos);
  end;
  {$ELSE}
  else if FPaThread <> nil then
    FPaThread.Looping := ALoop;
  {$ENDIF}
end;

function THybridAudioEngine.GetPlaybackRate: Single;
begin
  Result := FPlaybackRate;
end;

procedure THybridAudioEngine.SetPlaybackRate(Rate: Single);
var
  CurPos: Integer;
begin
  FPlaybackRate := EnsureRange(Rate, 0.25, 4.0);
  if FUseBassForCurrent and (FBassChannel <> 0) then
    BASS_ChannelSetAttribute(FBassChannel, BASS_ATTRIB_FREQ, FBassOrigFreq * FPlaybackRate)
  else if FPlaying then
  begin
    CurPos := GetBuiltinPositionMs;
    StartBuiltinFromMs(CurPos);
  end;
end;

function THybridAudioEngine.GetBackendKind: TAudioBackendKind;
begin
  if FBassAvailable then
    Result := abBASS
  else
    Result := abBuiltin;
end;

function THybridAudioEngine.GetBackendName: string;
begin
  if FBassAvailable then
    Result := 'BASS Audio (WAV/MP3/FLAC/OGG/AIFF)'
  else
    {$IFDEF WINDOWS}
    Result := 'Built-in WinMM (WAV)';
    {$ELSE}
    if FPaLib <> NilHandle then
      Result := 'Built-in PulseAudio/PipeWire (WAV)'
    else
      Result := 'No Audio Output (install libpulse0 or libbass.so)';
    {$ENDIF}
end;

procedure THybridAudioEngine.Tick;
begin
  if FUseBassForCurrent and (FBassChannel <> 0) then
  begin
    if FPlaying and (BASS_ChannelIsActive(FBassChannel) = BASS_ACTIVE_STOPPED) then
    begin
      FPlaying := False;
      FPaused := False;
    end;
  end
  {$IFDEF WINDOWS}
  else if FPlaying and (FWaveOut <> 0) then
  begin
    if (FWaveHdr.dwFlags and WHDR_DONE) <> 0 then
    begin
      if FLooping then
        StartBuiltinFromMs(0)
      else
      begin
        FPlaying := False;
        FPaused := False;
        FPlayStartMs := 0;
        CloseBuiltinOut;
      end;
    end;
  end;
  {$ELSE}
  else if FPlaying and (FPaThread <> nil) and FPaThread.Completed then
  begin
    FPlaying := False;
    FPaused := False;
    FPlayStartMs := 0;
    CloseBuiltinOut;
  end;
  {$ENDIF}
end;

end.
