unit uSettingsDialog;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, StdCtrls, ExtCtrls, Dialogs,
  uTypes, uTheme, uConfig, uSqliteDatabase, uSampleRepository, uAudioEngine;

type
  TSettingsDialog = class(TForm)
  private
    FConfig: TAppConfig;
    FDb: TSqliteDatabase;
    FRepo: TSampleRepository;
    FEdDbPath: TEdit;
    FCbTheme: TComboBox;
    FCbAudioEngine: TComboBox;
    FAudioEngineValues: TStringList;
    FChkAutoCatalog: TCheckBox;
    FChkAutoPlay: TCheckBox;
    FLblStatus: TLabel;
    FLibraryCleared: Boolean;
    FThemeChanged: Boolean;
    FAudioEngineChanged: Boolean;
    procedure OnBrowseDb(Sender: TObject);
    procedure OnCompactDatabase(Sender: TObject);
    procedure OnClearLibrary(Sender: TObject);
    procedure OnSaveClick(Sender: TObject);
  public
    constructor CreateDialog(AOwner: TComponent; AConfig: TAppConfig;
      ADb: TSqliteDatabase; ARepo: TSampleRepository; AAudio: IAudioEngine);
    destructor Destroy; override;
    property LibraryCleared: Boolean read FLibraryCleared;
    property ThemeChanged: Boolean read FThemeChanged;
    property AudioEngineChanged: Boolean read FAudioEngineChanged;
  end;

implementation

function FormatBytes(Bytes: Int64): string;
begin
  if Bytes >= 1024 * 1024 then
    Result := Format('%.2f MB', [Bytes / (1024.0 * 1024.0)])
  else if Bytes >= 1024 then
    Result := Format('%.1f KB', [Bytes / 1024.0])
  else
    Result := Format('%d B', [Bytes]);
end;

constructor TSettingsDialog.CreateDialog(AOwner: TComponent; AConfig: TAppConfig;
  ADb: TSqliteDatabase; ARepo: TSampleRepository; AAudio: IAudioEngine);
var
  Lbl: TLabel;
  BtnBrowse, BtnCompact, BtnClear, BtnSave, BtnCancel: TButton;
  StatusText: string;
  BassPresent: Boolean;
  SelIdx, I: Integer;
begin
  inherited CreateNew(AOwner);
  FConfig := AConfig;
  FDb := ADb;
  FRepo := ARepo;
  FLibraryCleared := False;
  FThemeChanged := False;
  FAudioEngineChanged := False;
  FAudioEngineValues := TStringList.Create;

  Caption := 'Simple Sample Browser Settings';
  Width := 580;
  Height := 420;
  Position := poOwnerFormCenter;
  Color := CLR_BROWSER_BG;
  Font.Color := CLR_TEXT_PRIMARY;
  EnableWinDarkTitleBar(Handle, IsCurrentThemeDark);

  Lbl := TLabel.Create(Self);
  Lbl.Parent := Self;
  Lbl.Left := 16; Lbl.Top := 16;
  Lbl.Caption := 'Embedded SQLite Database File (.db):';

  FEdDbPath := TEdit.Create(Self);
  FEdDbPath.Parent := Self;
  FEdDbPath.Left := 16; FEdDbPath.Top := 38; FEdDbPath.Width := 450;
  FEdDbPath.Text := FConfig.ResolveDatabasePath;

  BtnBrowse := TButton.Create(Self);
  BtnBrowse.Parent := Self;
  BtnBrowse.Left := 474; BtnBrowse.Top := 37; BtnBrowse.Width := 84;
  BtnBrowse.Caption := 'Browse...';
  BtnBrowse.OnClick := @OnBrowseDb;

  Lbl := TLabel.Create(Self);
  Lbl.Parent := Self;
  Lbl.Left := 16; Lbl.Top := 78;
  Lbl.Caption := 'Theme:';

  FCbTheme := TComboBox.Create(Self);
  FCbTheme.Parent := Self;
  FCbTheme.Left := 120; FCbTheme.Top := 74; FCbTheme.Width := 180;
  FCbTheme.Style := csDropDownList;
  FCbTheme.Items.Add('Dark');
  FCbTheme.Items.Add('Light');
  FCbTheme.Items.Add('Light+ (VS Code)');
  FCbTheme.Items.Add('System (Dark Gray)');
  case FConfig.ThemeMode of
    tmLight: FCbTheme.ItemIndex := 1;
    tmLightPlus: FCbTheme.ItemIndex := 2;
    tmSystem: FCbTheme.ItemIndex := 3;
  else
    FCbTheme.ItemIndex := 0;
  end;

  Lbl := TLabel.Create(Self);
  Lbl.Parent := Self;
  Lbl.Left := 16; Lbl.Top := 112;
  Lbl.Caption := 'Sound Engine:';

  FCbAudioEngine := TComboBox.Create(Self);
  FCbAudioEngine.Parent := Self;
  FCbAudioEngine.Left := 120; FCbAudioEngine.Top := 108; FCbAudioEngine.Width := 346;
  FCbAudioEngine.Style := csDropDownList;

  BassPresent := IsBassLibraryPresent(FConfig.BassDllPath) or (AAudio.GetBackendKind = abBASS);
  if BassPresent then
  begin
    FCbAudioEngine.Items.Add('Auto (Prefer BASS)');
    FAudioEngineValues.Add('auto');
    FCbAudioEngine.Items.Add('BASS Audio (WAV/MP3/FLAC/OGG/AIFF)');
    FAudioEngineValues.Add('bass');
  end;
  FCbAudioEngine.Items.Add(BuiltinAudioBackendName);
  FAudioEngineValues.Add('builtin');

  SelIdx := FAudioEngineValues.Count - 1;
  for I := 0 to FAudioEngineValues.Count - 1 do
    if SameText(FAudioEngineValues[I], FConfig.AudioBackendPref) then
    begin
      SelIdx := I;
      Break;
    end;
  FCbAudioEngine.ItemIndex := SelIdx;

  FChkAutoCatalog := TCheckBox.Create(Self);
  FChkAutoCatalog.Parent := Self;
  FChkAutoCatalog.Left := 16; FChkAutoCatalog.Top := 150;
  FChkAutoCatalog.Caption := 'Auto-create Catalog from top-level dropped folder name';
  FChkAutoCatalog.Checked := FConfig.AutoCatalogFromRootFolder;

  FChkAutoPlay := TCheckBox.Create(Self);
  FChkAutoPlay.Parent := Self;
  FChkAutoPlay.Left := 16; FChkAutoPlay.Top := 178;
  FChkAutoPlay.Caption := 'Auto-play sample when selected in browser';
  FChkAutoPlay.Checked := FConfig.AutoPlayOnSelect;

  StatusText := Format(
    'Engine Status:' + LineEnding +
    '  - SQLite FTS5: %s (Trigram: %s)' + LineEnding +
    '  - Vector Table (sqlite-vec vec0): %s' + LineEnding +
    '  - Storage: Int8 Quantized Vectors + Zlib Waveform Peaks' + LineEnding +
    '  - Active Sound Engine: %s',
    [BoolToStr(FDb.Fts5Enabled, 'Enabled', 'Disabled (LIKE fallback)'),
     BoolToStr(FDb.Fts5Trigram, 'Yes', 'No'),
     BoolToStr(FDb.Vec0Loaded, 'Loaded (vec0 SQL)', 'Native Pascal Cosine Fallback'),
     AAudio.GetBackendName]);

  FLblStatus := TLabel.Create(Self);
  FLblStatus.Parent := Self;
  FLblStatus.Left := 16; FLblStatus.Top := 214;
  FLblStatus.Caption := StatusText;
  FLblStatus.Font.Color := CLR_TEXT_MUTED;

  BtnCompact := TButton.Create(Self);
  BtnCompact.Parent := Self;
  BtnCompact.Left := 16; BtnCompact.Top := 348; BtnCompact.Width := 142;
  BtnCompact.Caption := 'Compact Database';
  BtnCompact.OnClick := @OnCompactDatabase;

  BtnClear := TButton.Create(Self);
  BtnClear.Parent := Self;
  BtnClear.Left := 166; BtnClear.Top := 348; BtnClear.Width := 130;
  BtnClear.Caption := 'Clear Library DB';
  BtnClear.OnClick := @OnClearLibrary;

  BtnSave := TButton.Create(Self);
  BtnSave.Parent := Self;
  BtnSave.Left := 384; BtnSave.Top := 348; BtnSave.Width := 85;
  BtnSave.Caption := 'Save';
  BtnSave.Default := True;
  BtnSave.OnClick := @OnSaveClick;

  BtnCancel := TButton.Create(Self);
  BtnCancel.Parent := Self;
  BtnCancel.Left := 476; BtnCancel.Top := 348; BtnCancel.Width := 85;
  BtnCancel.Caption := 'Cancel';
  BtnCancel.ModalResult := mrCancel;
end;

destructor TSettingsDialog.Destroy;
begin
  FAudioEngineValues.Free;
  inherited Destroy;
end;

procedure TSettingsDialog.OnBrowseDb(Sender: TObject);
var
  Dlg: TSaveDialog;
begin
  Dlg := TSaveDialog.Create(Self);
  try
    Dlg.Filter := 'SQLite Database (*.db)|*.db|All Files (*.*)|*.*';
    Dlg.FileName := FEdDbPath.Text;
    if Dlg.Execute then
      FEdDbPath.Text := Dlg.FileName;
  finally
    Dlg.Free;
  end;
end;

procedure TSettingsDialog.OnCompactDatabase(Sender: TObject);
var
  BeforeSz, AfterSz: Int64;
begin
  Screen.Cursor := crHourGlass;
  try
    FRepo.CompactDatabase(BeforeSz, AfterSz);
  finally
    Screen.Cursor := crDefault;
  end;
  ShowMessage(Format(
    'Database compacted using Int8 vector quantization, zlib waveform compression, and SQLite VACUUM.' +
    LineEnding + 'Size: %s -> %s',
    [FormatBytes(BeforeSz), FormatBytes(AfterSz)]));
end;

procedure TSettingsDialog.OnClearLibrary(Sender: TObject);
begin
  if MessageDlg('Clear Library',
    'Remove all indexed folders and samples from the database? (Files on disk are not deleted.)',
    mtConfirmation, [mbYes, mbNo], 0) = mrYes then
  begin
    FRepo.ClearLibrary;
    FLibraryCleared := True;
    ShowMessage('Library cleared and compacted.');
  end;
end;

procedure TSettingsDialog.OnSaveClick(Sender: TObject);
var
  NewTheme: TAppThemeMode;
  NewAudioPref: string;
begin
  case FCbTheme.ItemIndex of
    1: NewTheme := tmLight;
    2: NewTheme := tmLightPlus;
    3: NewTheme := tmSystem;
  else
    NewTheme := tmDark;
  end;
  if NewTheme <> FConfig.ThemeMode then
  begin
    FConfig.ThemeMode := NewTheme;
    FThemeChanged := True;
  end;

  if (FCbAudioEngine.ItemIndex >= 0) and (FCbAudioEngine.ItemIndex < FAudioEngineValues.Count) then
  begin
    NewAudioPref := FAudioEngineValues[FCbAudioEngine.ItemIndex];
    if not SameText(NewAudioPref, FConfig.AudioBackendPref) then
    begin
      FConfig.AudioBackendPref := NewAudioPref;
      FAudioEngineChanged := True;
    end;
  end;

  FConfig.DatabasePath := Trim(FEdDbPath.Text);
  FConfig.AutoCatalogFromRootFolder := FChkAutoCatalog.Checked;
  FConfig.AutoPlayOnSelect := FChkAutoPlay.Checked;
  FConfig.Save;
  ModalResult := mrOK;
end;

end.
