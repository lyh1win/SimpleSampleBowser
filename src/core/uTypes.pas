unit uTypes;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils;

const
  TEXT_EMBEDDING_DIM = 256;
  AUDIO_EMBEDDING_DIM = 64;
  WAVEFORM_PEAK_COUNT = 512;

type
  TFloatVector = array of Single;
  TWaveformPeak = packed record
    MinVal: ShortInt; // -128..127
    MaxVal: ShortInt; // -128..127
  end;
  TWaveformPeaks = array of TWaveformPeak;

  TSampleType = (stUnknown, stLoop, stOneShot);
  TAppThemeMode = (tmDark, tmLight, tmLightPlus, tmSystem);

  TCatalogInfo = record
    Id: Int64;
    Name: string;
    Description: string;
    CoverPath: string;
  end;
  TCatalogArray = array of TCatalogInfo;

  TCatalogRule = record
    Id: Int64;
    CatalogId: Int64;
    CatalogName: string;
    Pattern: string;
    MatchTarget: string; // 'path', 'filename', 'both'
    IsRegex: Boolean;
    Priority: Integer;
  end;
  TCatalogRuleArray = array of TCatalogRule;

  TFolderNodeData = record
    Id: Int64;
    ParentId: Int64;
    RootName: string;
    FolderName: string;
    FullPath: string;
    VirtualPath: string;
    CoverPath: string;
    SampleCount: Integer;
  end;
  TFolderArray = array of TFolderNodeData;

  TSampleItem = record
    Id: Int64;
    FolderId: Int64;
    FileName: string;
    FullPath: string;
    VirtualPath: string;
    FileExt: string;
    FileSize: Int64;
    FileMTime: Int64;
    FileHash: string;

    DurationMs: Integer;
    SampleRate: Integer;
    Channels: Integer;
    BitDepth: Integer;

    Genre: string;
    Instrument: string;
    MusicalKey: string;
    BPM: Single;
    SampleType: TSampleType;
    Tags: string;

    CoverPath: string;
    CatalogNames: string; // comma-separated display string
    WaveformPeaks: TWaveformPeaks;
    TextEmbedding: TFloatVector;
    AudioEmbedding: TFloatVector;

    SimilarityScore: Single; // populated during vector search
    IsOffline: Boolean;      // runtime offline status (deleted/open error)
  end;
  TSampleArray = array of TSampleItem;

  TSearchMode = (smKeyword, smSemanticText, smSimilarAudio);

  TSearchFilter = record
    QueryText: string;
    LibraryFilterText: string; // secondary "filter library" box
    FolderId: Int64;           // 0 = all folders
    IncludeSubfolders: Boolean;
    Genre: string;
    Instrument: string;
    MusicalKey: string;
    SampleType: string;        // '', 'loop', 'one_shot'
    FileExt: string;
    CatalogName: string;
    BpmMin: Single;
    BpmMax: Single;
    SearchMode: TSearchMode;
    SimilarToSampleId: Int64;
    DuplicatesOnly: Boolean;
    Limit: Integer;
  end;

  TFacetLists = record
    Genres: TStringList;
    Instruments: TStringList;
    Keys: TStringList;
    Catalogs: TStringList;
    Formats: TStringList;
  end;

  TImportTarget = record
    DiskPath: string;
    ParentFolderId: Int64;
    RootName: string;
    StopRootPath: string;
    VirtualParent: string;
    PruneMissing: Boolean;
  end;
  TImportTargetArray = array of TImportTarget;

  TImportProgress = record
    TotalFiles: Integer;
    TotalScanned: Integer;
    ImportedCount: Integer;
    SkippedCount: Integer;
    RemovedCount: Integer;
    CompletedFolderGen: Integer;
    StatusText: string;
    CurrentFile: string;
    CurrentPath: string;
    Cancelled: Boolean;
    Finished: Boolean;
    ErrorMessage: string;
  end;

function SampleTypeToStr(AType: TSampleType): string;
function StrToSampleType(const S: string): TSampleType;
function SampleTypeToDisplay(AType: TSampleType): string;
function FormatDurationMs(DurationMs: Integer): string;
function DefaultSearchFilter: TSearchFilter;

implementation

function SampleTypeToStr(AType: TSampleType): string;
begin
  case AType of
    stLoop: Result := 'loop';
    stOneShot: Result := 'one_shot';
  else
    Result := 'unknown';
  end;
end;

function StrToSampleType(const S: string): TSampleType;
var
  Lower: string;
begin
  Lower := LowerCase(Trim(S));
  if (Lower = 'loop') or (Lower = 'loops') then
    Result := stLoop
  else if (Lower = 'one_shot') or (Lower = 'oneshot') or (Lower = 'one-shot') or (Lower = 'one shot') then
    Result := stOneShot
  else
    Result := stUnknown;
end;

function SampleTypeToDisplay(AType: TSampleType): string;
begin
  case AType of
    stLoop: Result := 'Loop';
    stOneShot: Result := 'One-Shot';
  else
    Result := 'Unknown';
  end;
end;

function FormatDurationMs(DurationMs: Integer): string;
var
  TotalSec, Mins, Secs, Tenths: Integer;
begin
  if DurationMs <= 0 then
  begin
    Result := '0:00.0';
    Exit;
  end;
  TotalSec := DurationMs div 1000;
  Mins := TotalSec div 60;
  Secs := TotalSec mod 60;
  Tenths := (DurationMs mod 1000) div 100;
  Result := Format('%d:%.2d.%d', [Mins, Secs, Tenths]);
end;

function DefaultSearchFilter: TSearchFilter;
begin
  FillChar(Result, SizeOf(Result), 0);
  Result.IncludeSubfolders := True;
  Result.SearchMode := smSemanticText; // Vector search by default
  Result.DuplicatesOnly := False;
  Result.Limit := 2000;
end;

end.
