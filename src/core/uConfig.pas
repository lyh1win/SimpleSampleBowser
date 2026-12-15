unit uConfig;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, IniFiles, uTypes;

type
  TAppConfig = class
  private
    FIniPath: string;
  public
    DatabasePath: string;
    AutoCatalogFromRootFolder: Boolean;
    AutoPlayOnSelect: Boolean;
    LoopPreview: Boolean;
    Volume: Single;
    ShowRightInspector: Boolean;
    ShowWaveformInList: Boolean;
    ThemeMode: TAppThemeMode;
    AudioBackendPref: string; // 'auto', 'builtin', 'bass'
    BassDllPath: string;
    Vec0DllPath: string;

    constructor Create(const AIniPath: string = '');
    procedure Load;
    procedure Save;
    function ResolveDatabasePath: string;
  end;

implementation

constructor TAppConfig.Create(const AIniPath: string);
var
  ExeDir: string;
begin
  inherited Create;
  ExeDir := ExtractFilePath(ParamStr(0));
  if AIniPath <> '' then
    FIniPath := AIniPath
  else
    FIniPath := IncludeTrailingPathDelimiter(ExeDir) + 'SampleBrowser.ini';

  DatabasePath := IncludeTrailingPathDelimiter(ExeDir) + 'library.db';
  AutoCatalogFromRootFolder := True;
  AutoPlayOnSelect := True;
  LoopPreview := False;
  Volume := 0.85;
  ShowRightInspector := True;
  ShowWaveformInList := False;
  ThemeMode := tmDark;
  AudioBackendPref := 'auto';
  {$IFDEF WINDOWS}
  BassDllPath := IncludeTrailingPathDelimiter(ExeDir) + 'bass.dll';
  Vec0DllPath := IncludeTrailingPathDelimiter(ExeDir) + 'vec0.dll';
  {$ELSE}
  BassDllPath := IncludeTrailingPathDelimiter(ExeDir) + 'libbass.so';
  Vec0DllPath := IncludeTrailingPathDelimiter(ExeDir) + 'vec0.so';
  {$ENDIF}
end;

procedure TAppConfig.Load;
var
  Ini: TIniFile;
  ThemeStr: string;
begin
  if not FileExists(FIniPath) then
    Exit;
  Ini := TIniFile.Create(FIniPath);
  try
    DatabasePath := Ini.ReadString('Database', 'Path', DatabasePath);
    Vec0DllPath := Ini.ReadString('Database', 'Vec0DllPath', Vec0DllPath);
    AutoCatalogFromRootFolder := Ini.ReadBool('Import', 'AutoCatalogFromRootFolder', AutoCatalogFromRootFolder);
    AutoPlayOnSelect := Ini.ReadBool('Player', 'AutoPlayOnSelect', AutoPlayOnSelect);
    LoopPreview := Ini.ReadBool('Player', 'LoopPreview', LoopPreview);
    Volume := Ini.ReadFloat('Player', 'Volume', Volume);
    if Volume < 0.0 then Volume := 0.0;
    if Volume > 1.0 then Volume := 1.0;
    ShowRightInspector := Ini.ReadBool('UI', 'ShowRightInspector', ShowRightInspector);
    ThemeStr := LowerCase(Trim(Ini.ReadString('UI', 'ThemeMode', 'dark')));
    if ThemeStr = 'light' then ThemeMode := tmLight
    else if (ThemeStr = 'light+') or (ThemeStr = 'lightplus') then ThemeMode := tmLightPlus
    else if ThemeStr = 'system' then ThemeMode := tmSystem
    else ThemeMode := tmDark;
    AudioBackendPref := LowerCase(Trim(Ini.ReadString('Audio', 'Backend', AudioBackendPref)));
    if (AudioBackendPref <> 'auto') and (AudioBackendPref <> 'builtin') and (AudioBackendPref <> 'bass') then
      AudioBackendPref := 'auto';
    BassDllPath := Ini.ReadString('Audio', 'BassDllPath', BassDllPath);
  finally
    Ini.Free;
  end;
end;

procedure TAppConfig.Save;
var
  Ini: TIniFile;
  ThemeStr: string;
begin
  Ini := TIniFile.Create(FIniPath);
  try
    case ThemeMode of
      tmLight: ThemeStr := 'light';
      tmLightPlus: ThemeStr := 'light+';
      tmSystem: ThemeStr := 'system';
    else
      ThemeStr := 'dark';
    end;
    Ini.WriteString('Database', 'Path', DatabasePath);
    Ini.WriteString('Database', 'Vec0DllPath', Vec0DllPath);
    Ini.WriteBool('Import', 'AutoCatalogFromRootFolder', AutoCatalogFromRootFolder);
    Ini.WriteBool('Player', 'AutoPlayOnSelect', AutoPlayOnSelect);
    Ini.WriteBool('Player', 'LoopPreview', LoopPreview);
    Ini.WriteFloat('Player', 'Volume', Volume);
    Ini.WriteBool('UI', 'ShowRightInspector', ShowRightInspector);
    Ini.WriteString('UI', 'ThemeMode', ThemeStr);
    Ini.WriteString('Audio', 'Backend', AudioBackendPref);
    Ini.WriteString('Audio', 'BassDllPath', BassDllPath);
  finally
    Ini.Free;
  end;
end;

function TAppConfig.ResolveDatabasePath: string;
begin
  Result := Trim(DatabasePath);
  if Result = '' then
    Result := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) + 'library.db';
end;

end.
