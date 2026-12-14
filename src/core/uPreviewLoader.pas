unit uPreviewLoader;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, SyncObjs, uTypes, uSampleRepository, uWavReader;

type
  TPreviewLoadResult = record
    Generation: Integer;
    SampleId: Int64;
    FullPath: string;
    FileName: string;
    AutoPlay: Boolean;
    FileError: Boolean;
    HasWavMemory: Boolean;
    WavInfo: TWavInfo;
    PcmBytes: TBytes;
    Peaks: TWaveformPeaks;
    Done: Boolean;
  end;

  TPreviewLoadThread = class(TThread)
  private
    FRepo: TSampleRepository;
    FPreferBass: Boolean;
    FLock: TCriticalSection;
    FResult: TPreviewLoadResult;
  protected
    procedure Execute; override;
  public
    constructor Create(ARepo: TSampleRepository; AGeneration: Integer;
      const ASample: TSampleItem; AAutoPlay, APreferBass: Boolean);
    destructor Destroy; override;
    function TryGetResult(out ARes: TPreviewLoadResult): Boolean;
  end;

implementation

const
  MAX_PRELOAD_WAV_BYTES = 64 * 1024 * 1024; // 64 MB cap for in-memory preload

constructor TPreviewLoadThread.Create(ARepo: TSampleRepository;
  AGeneration: Integer; const ASample: TSampleItem; AAutoPlay,
  APreferBass: Boolean);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FRepo := ARepo;
  FPreferBass := APreferBass;
  FLock := TCriticalSection.Create;

  FillChar(FResult, SizeOf(FResult), 0);
  FResult.Generation := AGeneration;
  FResult.SampleId := ASample.Id;
  FResult.FullPath := ASample.FullPath;
  FResult.FileName := ASample.FileName;
  FResult.AutoPlay := AAutoPlay;
  FResult.Done := False;
end;

destructor TPreviewLoadThread.Destroy;
begin
  FLock.Free;
  inherited Destroy;
end;

function TPreviewLoadThread.TryGetResult(out ARes: TPreviewLoadResult): Boolean;
begin
  FLock.Enter;
  try
    Result := FResult.Done;
    if Result then
      ARes := FResult;
  finally
    FLock.Leave;
  end;
end;

procedure TPreviewLoadThread.Execute;
var
  Peaks: TWaveformPeaks;
  WavInfo: TWavInfo;
  Pcm: TBytes;
  FS: TFileStream;
  FullPath: string;
  HasError, HasMem: Boolean;
begin
  FullPath := FResult.FullPath;
  SetLength(Peaks, 0);
  FillChar(WavInfo, SizeOf(WavInfo), 0);
  SetLength(Pcm, 0);
  HasError := False;
  HasMem := False;

  try
    if not Terminated then
      Peaks := FRepo.GetSampleWaveformPeaks(FResult.SampleId);

    if Terminated then Exit;

    if not FileExists(FullPath) then
    begin
      HasError := True;
    end
    else if (not FPreferBass) and SameText(ExtractFileExt(FullPath), '.wav') then
    begin
      WavInfo := ReadWavInfoAndPeaks(FullPath, False);
      if (not WavInfo.Valid) or (WavInfo.DataSize <= 0) then
        HasError := True
      else if WavInfo.DataSize <= MAX_PRELOAD_WAV_BYTES then
      begin
        try
          FS := TFileStream.Create(FullPath, fmOpenRead or fmShareDenyNone);
          try
            SetLength(Pcm, WavInfo.DataSize);
            FS.Position := WavInfo.DataOffset;
            FS.ReadBuffer(Pcm[0], WavInfo.DataSize);
            HasMem := True;
          finally
            FS.Free;
          end;
        except
          HasError := True;
        end;
      end;
    end
    else
    begin
      // Verify file is readable on disk (catches offline / permission / locked errors)
      try
        FS := TFileStream.Create(FullPath, fmOpenRead or fmShareDenyNone);
        FS.Free;
      except
        HasError := True;
      end;
    end;
  except
    HasError := True;
  end;

  FLock.Enter;
  try
    FResult.Peaks := Peaks;
    FResult.WavInfo := WavInfo;
    FResult.PcmBytes := Pcm;
    FResult.HasWavMemory := HasMem;
    FResult.FileError := HasError;
    FResult.Done := True;
  finally
    FLock.Leave;
  end;
end;

end.
