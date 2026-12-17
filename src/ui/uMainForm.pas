unit uMainForm;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, Dialogs, ExtCtrls, StdCtrls,
  ComCtrls, Menus, Clipbrd,
  {$IFDEF USE_LAZ_VT}laz.VirtualTrees{$ELSE}VirtualTrees{$ENDIF},
  uTypes, uConfig, uTheme, uSqliteDatabase, uSampleRepository,
  uImportWorker, uPreviewLoader, uSearchWorker, uAudioEngine, uWaveformControl, uFilterBar,
  uSettingsDialog, uCatalogRulesDialog, uSplashForm;

type
  TNodeKind = (nkFolder, nkSample);
  TOfflineState = (osUnknown, osOnline, osOffline);

  TTreeNodeData = record
    Kind: TNodeKind;
    OfflineState: TOfflineState;
    Folder: TFolderNodeData;
    Sample: TSampleItem;
  end;
  PTreeNodeData = ^TTreeNodeData;

  TBrowserViewMode = (bvmLibraryFolders, bvmAllSamples);

  TQueuedImportJob = record
    Targets: TImportTargetArray;
    IsResync: Boolean;
  end;

  TMainForm = class(TForm)
  private
    FConfig: TAppConfig;
    FDb: TSqliteDatabase;
    FRepo: TSampleRepository;
    FAudio: IAudioEngine;
    FImportWorker: TImportWorker;
    FImportQueue: array of TQueuedImportJob;
    FLastSeenFolderGen: Integer;
    FLastLiveRefreshTick: QWord;
    FPendingDropPaths: TStringList;
    FViewMode: TBrowserViewMode;
    FCurrentSample: TSampleItem;
    FHasCurrentSample: Boolean;
    FLastLoadedCover: string;
    FUpdatingSearchText: Boolean;
    FSimilarDisplayActive: Boolean;

    // Threaded preview state
    FPreviewGen: Integer;
    FPreviewThread: TPreviewLoadThread;
    FOldPreviewThreads: TList;

    // Threaded search state (used for duplicates search)
    FSearchGen: Integer;
    FSearchThread: TSearchWorker;
    FOldSearchThreads: TList;

    // Window title status parts
    FImportTitleStatus: string;
    FPreviewTitleStatus: string;
    FSearchTitleStatus: string;

    // Top Header
    FPnlHeader: TPanel;
    FLblLogo: TLabel;
    FPnlSearchBox: TPanel;
    FEdGlobalSearch: TEdit;
    FBtnClearGlobal: TLabel;
    FLblCount: TLabel;
    FBtnResyncAll: TPanel;
    FBtnCatalogRules: TPanel;
    FBtnSettings: TPanel;

    // Filter Bar
    FFilterBar: TFilterBar;

    // Sub Toolbar
    FPnlSubBar: TPanel;
    FBtnTabAll: TPanel;
    FBtnTabLibrary: TPanel;
    FPnlLibFilterBox: TPanel;
    FEdLibFilter: TEdit;
    FBtnAddSamples: TPanel;
    FBtnTagAll: TPanel;
    FBtnFindSimilar: TPanel;
    FBtnToggleInspector: TPanel;
    FAddMenu: TPopupMenu;

    // Main Split Area
    FPnlBody: TPanel;
    FTree: TVirtualStringTree;
    FTreeContextMenu: TPopupMenu;
    FMenuResyncFolder: TMenuItem;
    FMenuResyncSep: TMenuItem;
    FMenuShowInExplorer: TMenuItem;
    FMenuCopyPath: TMenuItem;
    FMenuRemoveFromLibrary: TMenuItem;
    FContextKind: TNodeKind;
    FContextFolder: TFolderNodeData;
    FContextSample: TSampleItem;
    FHasContextNode: Boolean;
    FSplitterRight: TSplitter;
    FPnlInspector: TPanel;
    FImgInspectorCover: TImage;
    FPnlInspectorCoverFrame: TPanel;
    FLblInspName: TLabel;
    FLblInspSpecs: TLabel;
    FEdInspGenre: TEdit;
    FEdInspInst: TEdit;
    FEdInspKey: TEdit;
    FEdInspBpm: TEdit;
    FCbInspType: TComboBox;
    FEdInspTags: TEdit;
    FLblInspCatalogs: TLabel;
    FBtnInspSave: TButton;
    FBtnInspSimilar: TButton;

    // Bottom Preview Deck
    FPnlDeck: TPanel;
    FPnlDeckTop: TPanel;
    FPnlDeckBottom: TPanel;
    FLblDeckBpm: TLabel;
    FBtnRateHalf: TPanel;
    FBtnRateNormal: TPanel;
    FBtnRateDouble: TPanel;
    FBtnLoop: TPanel;
    FBtnAutoPlay: TPanel;
    FLblVol: TLabel;
    FTrackVolume: TTrackBar;
    FBtnZoomOut: TPanel;
    FBtnZoomIn: TPanel;
    FBtnZoomFit: TPanel;

    // Bottom Status Bar (very bottom of app)
    FPnlStatusBar: TPanel;
    FLblImportStatus: TLabel;
    FLblEngineStatus: TLabel;

    FPnlDeckCover: TPanel;
    FImgDeckCover: TImage;
    FPnlTransport: TPanel;
    FBtnPlayPause: TPanel;
    FBtnStop: TPanel;
    FWaveform: TWaveformControl;

    FSearchDebounce: TTimer;
    FPlayTimer: TTimer;
    FImportTimer: TTimer;

    procedure BuildUI;
    function CreateFlatButton(AParent: TWinControl; const ACaption: string;
      AWidth: Integer; AAlign: TAlign; AOnClick: TNotifyEvent): TPanel;
    procedure InitDatabase;
    procedure InitAudioEngine;
    procedure ApplyCurrentTheme;
    procedure UpdateWindowTitle;
    procedure RefreshBrowser;
    procedure PopulateFolderTree;
    procedure PopulateFlatSampleList;
    procedure RenderFlatSamples(const Samples: TSampleArray);
    function IsDuplicateSearchFilter(const F: TSearchFilter): Boolean;
    procedure PollSearchWorker;
    procedure RetireActiveSearchThread;
    procedure ReapOldSearchThreads(WaitAll: Boolean);
    procedure RefreshFacetsAndCount;
    procedure SelectAndLoadSample(const Sample: TSampleItem; AutoPlay: Boolean);
    procedure PollPreviewLoader;
    procedure RetireActivePreviewThread;
    procedure ReapOldPreviewThreads(WaitAll: Boolean);
    procedure MarkSampleOfflineInTree(SampleId: Int64);
    procedure LoadCoverImage(const CoverPath: string);
    procedure StartImportPaths(const Paths: TStrings);
    procedure StartImportTargets(const Targets: TImportTargetArray; IsResync: Boolean);
    procedure LaunchImportWorker(const Targets: TImportTargetArray; IsResync: Boolean);
    function QueuedTargetCount: Integer;
    function StartNextQueuedImport: Boolean;
    procedure DoDeferredImport(Data: PtrInt);
    procedure UpdateTransportButtons;
    procedure ClearCurrentPreview;

    // Events
    procedure FormDropFiles(Sender: TObject; const FileNames: array of string);
    procedure FormKeyDown(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure OnSearchEditChange(Sender: TObject);
    procedure OnClearGlobalClick(Sender: TObject);
    procedure OnSearchDebounceTimer(Sender: TObject);
    procedure OnFilterBarChanged(Sender: TObject);
    procedure OnTabAllClick(Sender: TObject);
    procedure OnTabLibraryClick(Sender: TObject);
    procedure OnAddSamplesClick(Sender: TObject);
    procedure OnAddFolderMenuClick(Sender: TObject);
    procedure OnAddFilesMenuClick(Sender: TObject);
    procedure OnTagAllClick(Sender: TObject);
    procedure OnFindSimilarClick(Sender: TObject);
    procedure OnToggleInspectorClick(Sender: TObject);
    procedure OnCatalogRulesClick(Sender: TObject);
    procedure OnResyncAllClick(Sender: TObject);
    procedure OnResyncFolderMenuClick(Sender: TObject);
    procedure OnShowInExplorerMenuClick(Sender: TObject);
    procedure OnCopyPathMenuClick(Sender: TObject);
    procedure OnRemoveFromLibraryMenuClick(Sender: TObject);
    procedure OnSettingsClick(Sender: TObject);
    procedure OnInspSaveClick(Sender: TObject);

    procedure OnPlayPauseClick(Sender: TObject);
    procedure OnStopClick(Sender: TObject);
    procedure OnLoopClick(Sender: TObject);
    procedure OnAutoPlayClick(Sender: TObject);
    procedure OnRateClick(Sender: TObject);
    procedure OnVolumeChange(Sender: TObject);
    procedure OnZoomOutClick(Sender: TObject);
    procedure OnZoomInClick(Sender: TObject);
    procedure OnZoomFitClick(Sender: TObject);
    procedure OnWaveformSeek(Sender: TObject; PositionMs: Integer);
    procedure OnPlayTimerTick(Sender: TObject);
    procedure OnImportTimerTick(Sender: TObject);

    // VirtualTree events
    procedure TreeGetNodeDataSize(Sender: TBaseVirtualTree; var NodeDataSize: Integer);
    procedure TreeFreeNode(Sender: TBaseVirtualTree; Node: PVirtualNode);
    procedure TreeGetText(Sender: TBaseVirtualTree; Node: PVirtualNode;
      Column: TColumnIndex; TextType: TVSTTextType; var CellText: string);
    procedure TreeBeforeCellPaint(Sender: TBaseVirtualTree;
      TargetCanvas: TCanvas; Node: PVirtualNode; Column: TColumnIndex;
      CellPaintMode: TVTCellPaintMode; CellRect: TRect; var ContentRect: TRect);
    procedure TreePaintText(Sender: TBaseVirtualTree;
      const TargetCanvas: TCanvas; Node: PVirtualNode; Column: TColumnIndex;
      TextType: TVSTTextType);
    procedure TreeChange(Sender: TBaseVirtualTree; Node: PVirtualNode);
    procedure TreeDblClick(Sender: TObject);
    procedure TreeContextPopup(Sender: TObject; MousePos: TPoint; var Handled: Boolean);
    procedure TreeHeaderClick(Sender: TVTHeader; HitInfo: TVTHeaderHitInfo);
    procedure TreeCompareNodes(Sender: TBaseVirtualTree; Node1, Node2: PVirtualNode;
      Column: TColumnIndex; var Result: Integer);
  public
    constructor CreateNew(AOwner: TComponent; Num: Integer = 0); override;
    destructor Destroy; override;
    procedure LoadLibraryOnStartup(AOnStatus: TStartupStatusProc = nil);
  end;

var
  MainForm: TMainForm;

implementation

uses
  LCLType, LCLIntf{$IFDEF WINDOWS}, Windows, ShellAPI{$ENDIF};

const
  BASE_WINDOW_TITLE = 'Simple Sample Browser';

constructor TMainForm.CreateNew(AOwner: TComponent; Num: Integer);
begin
  inherited CreateNew(AOwner, Num);
  FConfig := TAppConfig.Create;
  FConfig.Load;
  ApplyTheme(FConfig.ThemeMode);

  FPendingDropPaths := TStringList.Create;
  FOldPreviewThreads := TList.Create;
  FOldSearchThreads := TList.Create;
  FDb := TSqliteDatabase.Create;
  FRepo := TSampleRepository.Create(FDb);
  FViewMode := bvmLibraryFolders;
  FHasCurrentSample := False;
  FPreviewGen := 0;
  FPreviewThread := nil;
  FSearchGen := 0;
  FSearchThread := nil;
  FLastSeenFolderGen := 0;

  Caption := BASE_WINDOW_TITLE;
  Width := 1380;
  Height := 840;
  Position := poScreenCenter;
  Color := CLR_BROWSER_BG;
  Font.Name := 'Segoe UI';
  Font.Size := 9;
  Font.Color := CLR_TEXT_PRIMARY;
  AllowDropFiles := True;
  KeyPreview := True;
  OnDropFiles := @FormDropFiles;
  OnKeyDown := @FormKeyDown;

  InitAudioEngine;
  BuildUI;
  ApplyCurrentTheme;

  FSearchDebounce := TTimer.Create(Self);
  FSearchDebounce.Enabled := False;
  FSearchDebounce.Interval := 220;
  FSearchDebounce.OnTimer := @OnSearchDebounceTimer;

  FPlayTimer := TTimer.Create(Self);
  FPlayTimer.Interval := 40;
  FPlayTimer.OnTimer := @OnPlayTimerTick;
  FPlayTimer.Enabled := True;

  FImportTimer := TTimer.Create(Self);
  FImportTimer.Interval := 100;
  FImportTimer.OnTimer := @OnImportTimerTick;
  FImportTimer.Enabled := False;
end;

procedure TMainForm.LoadLibraryOnStartup(AOnStatus: TStartupStatusProc);
begin
  if Assigned(AOnStatus) then
    AOnStatus('Opening sample database...');
  InitDatabase;

  if Assigned(AOnStatus) then
    AOnStatus(Format('Loading %d samples into browser...', [FRepo.GetSampleCount]));
  RefreshBrowser;

  if Assigned(AOnStatus) then
    AOnStatus('Ready.');
end;

destructor TMainForm.Destroy;
begin
  SetLength(FImportQueue, 0);
  if FImportWorker <> nil then
  begin
    FImportWorker.Terminate;
    FImportWorker.WaitFor;
    FImportWorker.Free;
  end;
  RetireActivePreviewThread;
  ReapOldPreviewThreads(True);
  FOldPreviewThreads.Free;
  RetireActiveSearchThread;
  ReapOldSearchThreads(True);
  FOldSearchThreads.Free;
  FConfig.Save;
  FPendingDropPaths.Free;
  FAudio := nil;
  FRepo.Free;
  FDb.Free;
  FConfig.Free;
  inherited Destroy;
end;

procedure TMainForm.InitAudioEngine;
begin
  if FAudio <> nil then
  begin
    FAudio.Stop;
    FAudio := nil;
  end;
  FAudio := THybridAudioEngine.Create(FConfig.BassDllPath, FConfig.AudioBackendPref);
  FAudio.SetVolume(FConfig.Volume);
  FAudio.SetLooping(FConfig.LoopPreview);
  if FLblEngineStatus <> nil then
    FLblEngineStatus.Caption := FAudio.GetBackendName;
end;

procedure TMainForm.UpdateWindowTitle;
var
  Parts: string;
begin
  Parts := '';
  if FImportTitleStatus <> '' then
    Parts := FImportTitleStatus;
  if FSearchTitleStatus <> '' then
  begin
    if Parts <> '' then Parts := Parts + ' | ';
    Parts := Parts + FSearchTitleStatus;
  end;
  if FPreviewTitleStatus <> '' then
  begin
    if Parts <> '' then Parts := Parts + ' | ';
    Parts := Parts + FPreviewTitleStatus;
  end;
  if Parts <> '' then
    Caption := BASE_WINDOW_TITLE + ' [' + Parts + ']'
  else
    Caption := BASE_WINDOW_TITLE;
end;

function TMainForm.CreateFlatButton(AParent: TWinControl; const ACaption: string;
  AWidth: Integer; AAlign: TAlign; AOnClick: TNotifyEvent): TPanel;
begin
  Result := TPanel.Create(Self);
  Result.Parent := AParent;
  Result.Align := AAlign;
  Result.Width := AWidth;
  Result.BevelOuter := bvNone;
  Result.Color := CLR_CARD_BG;
  Result.Font.Color := CLR_TEXT_PRIMARY;
  Result.Font.Size := 8;
  Result.Font.Style := [fsBold];
  Result.Caption := ACaption;
  Result.Cursor := crHandPoint;
  Result.OnClick := AOnClick;
end;

procedure TMainForm.BuildUI;
var
  Col: TVirtualTreeColumn;
  MI: TMenuItem;
  Lbl: TLabel;
begin
  // 1. Top Header Bar
  FPnlHeader := TPanel.Create(Self);
  FPnlHeader.Parent := Self;
  FPnlHeader.Align := alTop;
  FPnlHeader.Height := 52;
  FPnlHeader.BevelOuter := bvNone;
  FPnlHeader.Color := CLR_HEADER_BG;

  FLblLogo := TLabel.Create(Self);
  FLblLogo.Parent := FPnlHeader;
  FLblLogo.Left := 16;
  FLblLogo.Top := 14;
  FLblLogo.Caption := 'Simple Sample Browser';
  FLblLogo.Font.Size := 13;
  FLblLogo.Font.Style := [fsBold];
  FLblLogo.Font.Color := CLR_TEXT_BRIGHT;

  FPnlSearchBox := TPanel.Create(Self);
  FPnlSearchBox.Parent := FPnlHeader;
  FPnlSearchBox.Left := 236;
  FPnlSearchBox.Top := 10;
  FPnlSearchBox.Width := 490;
  FPnlSearchBox.Height := 32;
  FPnlSearchBox.BevelOuter := bvNone;
  FPnlSearchBox.Color := CLR_TOOLBAR_BG;

  FEdGlobalSearch := TEdit.Create(Self);
  FEdGlobalSearch.Parent := FPnlSearchBox;
  FEdGlobalSearch.Left := 10;
  FEdGlobalSearch.Top := 6;
  FEdGlobalSearch.Width := 450;
  FEdGlobalSearch.BorderStyle := bsNone;
  FEdGlobalSearch.Color := CLR_TOOLBAR_BG;
  FEdGlobalSearch.Font.Color := CLR_TEXT_PRIMARY;
  FEdGlobalSearch.TextHint := 'Search by path, filename, tags, or "dup" for duplicates...';
  FEdGlobalSearch.OnChange := @OnSearchEditChange;

  FBtnClearGlobal := TLabel.Create(Self);
  FBtnClearGlobal.Parent := FPnlSearchBox;
  FBtnClearGlobal.Left := 468;
  FBtnClearGlobal.Top := 7;
  FBtnClearGlobal.Caption := 'x';
  FBtnClearGlobal.Font.Color := CLR_TEXT_MUTED;
  FBtnClearGlobal.Cursor := crHandPoint;
  FBtnClearGlobal.OnClick := @OnClearGlobalClick;

  FBtnSettings := CreateFlatButton(FPnlHeader, 'Settings', 84, alRight, @OnSettingsClick);
  FBtnSettings.BorderSpacing.Around := 10;
  FBtnCatalogRules := CreateFlatButton(FPnlHeader, 'Catalog Rules', 106, alRight, @OnCatalogRulesClick);
  FBtnCatalogRules.BorderSpacing.Around := 10;
  FBtnResyncAll := CreateFlatButton(FPnlHeader, 'Resync All', 94, alRight, @OnResyncAllClick);
  FBtnResyncAll.BorderSpacing.Around := 10;

  FLblCount := TLabel.Create(Self);
  FLblCount.Parent := FPnlHeader;
  FLblCount.Align := alRight;
  FLblCount.Layout := tlCenter;
  FLblCount.BorderSpacing.Right := 12;
  FLblCount.Caption := '0 samples';
  FLblCount.Font.Color := CLR_ACCENT_CYAN;
  FLblCount.Font.Style := [fsBold];

  // 2. Faceted Filter Bar
  FFilterBar := TFilterBar.Create(Self);
  FFilterBar.Parent := Self;
  FFilterBar.Align := alTop;
  FFilterBar.OnFilterChanged := @OnFilterBarChanged;

  // 3. Sub-Toolbar (Tabs + Filter Library + Actions)
  FPnlSubBar := TPanel.Create(Self);
  FPnlSubBar.Parent := Self;
  FPnlSubBar.Align := alTop;
  FPnlSubBar.Height := 38;
  FPnlSubBar.BevelOuter := bvNone;
  FPnlSubBar.Color := CLR_TOOLBAR_BG;

  FBtnTabAll := CreateFlatButton(FPnlSubBar, 'All Samples', 96, alLeft, @OnTabAllClick);
  FBtnTabLibrary := CreateFlatButton(FPnlSubBar, 'Library (Folders)', 126, alLeft, @OnTabLibraryClick);
  FBtnTabLibrary.Color := CLR_ROW_SELECTED;

  FPnlLibFilterBox := TPanel.Create(Self);
  FPnlLibFilterBox.Parent := FPnlSubBar;
  FPnlLibFilterBox.Left := 234;
  FPnlLibFilterBox.Top := 6;
  FPnlLibFilterBox.Width := 250;
  FPnlLibFilterBox.Height := 26;
  FPnlLibFilterBox.BevelOuter := bvNone;
  FPnlLibFilterBox.Color := CLR_WAVEFORM_BG;

  FEdLibFilter := TEdit.Create(Self);
  FEdLibFilter.Parent := FPnlLibFilterBox;
  FEdLibFilter.Left := 8;
  FEdLibFilter.Top := 4;
  FEdLibFilter.Width := 234;
  FEdLibFilter.BorderStyle := bsNone;
  FEdLibFilter.Color := CLR_WAVEFORM_BG;
  FEdLibFilter.Font.Color := CLR_TEXT_PRIMARY;
  FEdLibFilter.TextHint := 'filter library';
  FEdLibFilter.OnChange := @OnSearchEditChange;

  FBtnToggleInspector := CreateFlatButton(FPnlSubBar, 'Inspector', 82, alRight, @OnToggleInspectorClick);
  FBtnToggleInspector.BorderSpacing.Around := 5;
  FBtnTagAll := CreateFlatButton(FPnlSubBar, 'Tag All...', 84, alRight, @OnTagAllClick);
  FBtnTagAll.BorderSpacing.Around := 5;
  FBtnFindSimilar := CreateFlatButton(FPnlSubBar, 'Find Similar', 96, alRight, @OnFindSimilarClick);
  FBtnFindSimilar.BorderSpacing.Around := 5;
  FBtnAddSamples := CreateFlatButton(FPnlSubBar, '+ Add Samples...', 118, alRight, @OnAddSamplesClick);
  FBtnAddSamples.BorderSpacing.Around := 5;
  FBtnAddSamples.Color := CLR_ACCENT_BLUE;

  FAddMenu := TPopupMenu.Create(Self);
  MI := TMenuItem.Create(FAddMenu);
  MI.Caption := 'Add Folder (Recursive)...';
  MI.OnClick := @OnAddFolderMenuClick;
  FAddMenu.Items.Add(MI);
  MI := TMenuItem.Create(FAddMenu);
  MI.Caption := 'Add Audio Files...';
  MI.OnClick := @OnAddFilesMenuClick;
  FAddMenu.Items.Add(MI);

  // 4. Bottom Status Bar (very bottom edge of window)
  FPnlStatusBar := TPanel.Create(Self);
  FPnlStatusBar.Parent := Self;
  FPnlStatusBar.Align := alBottom;
  FPnlStatusBar.Height := 24;
  FPnlStatusBar.BevelOuter := bvNone;
  FPnlStatusBar.Color := CLR_WAVEFORM_BG;

  FLblImportStatus := TLabel.Create(Self);
  FLblImportStatus.Parent := FPnlStatusBar;
  FLblImportStatus.Align := alClient;
  FLblImportStatus.Layout := tlCenter;
  FLblImportStatus.BorderSpacing.Left := 12;
  FLblImportStatus.Caption := 'Ready — Drag & drop folders or audio files anywhere to import';
  FLblImportStatus.Font.Size := 8;
  FLblImportStatus.Font.Color := CLR_TEXT_MUTED;

  FLblEngineStatus := TLabel.Create(Self);
  FLblEngineStatus.Parent := FPnlStatusBar;
  FLblEngineStatus.Align := alRight;
  FLblEngineStatus.Layout := tlCenter;
  FLblEngineStatus.BorderSpacing.Right := 12;
  FLblEngineStatus.Caption := FAudio.GetBackendName;
  FLblEngineStatus.Font.Size := 8;
  FLblEngineStatus.Font.Color := CLR_TEXT_MUTED;

  // 5. Bottom Preview Deck (stacked above status bar)
  FPnlDeck := TPanel.Create(Self);
  FPnlDeck.Parent := Self;
  FPnlDeck.Align := alBottom;
  FPnlDeck.Height := 134;
  FPnlDeck.BevelOuter := bvNone;
  FPnlDeck.Color := CLR_DECK_BG;

  FPnlDeckTop := TPanel.Create(Self);
  FPnlDeckTop.Parent := FPnlDeck;
  FPnlDeckTop.Align := alTop;
  FPnlDeckTop.Height := 34;
  FPnlDeckTop.BevelOuter := bvNone;
  FPnlDeckTop.Color := CLR_TOOLBAR_BG;

  FLblDeckBpm := TLabel.Create(Self);
  FLblDeckBpm.Parent := FPnlDeckTop;
  FLblDeckBpm.Align := alLeft;
  FLblDeckBpm.Layout := tlCenter;
  FLblDeckBpm.BorderSpacing.Left := 12;
  FLblDeckBpm.BorderSpacing.Right := 14;
  FLblDeckBpm.Caption := 'BPM: --   KEY: --';
  FLblDeckBpm.Font.Color := CLR_TEXT_PRIMARY;
  FLblDeckBpm.Font.Style := [fsBold];

  FBtnRateHalf := CreateFlatButton(FPnlDeckTop, '/2', 36, alLeft, @OnRateClick);
  FBtnRateHalf.Tag := 50;
  FBtnRateHalf.BorderSpacing.Around := 4;
  FBtnRateNormal := CreateFlatButton(FPnlDeckTop, '1x', 36, alLeft, @OnRateClick);
  FBtnRateNormal.Tag := 100;
  FBtnRateNormal.BorderSpacing.Around := 4;
  FBtnRateNormal.Color := CLR_ROW_SELECTED;
  FBtnRateDouble := CreateFlatButton(FPnlDeckTop, 'x2', 36, alLeft, @OnRateClick);
  FBtnRateDouble.Tag := 200;
  FBtnRateDouble.BorderSpacing.Around := 4;

  FBtnLoop := CreateFlatButton(FPnlDeckTop, 'LOOP', 60, alLeft, @OnLoopClick);
  FBtnLoop.BorderSpacing.Around := 4;
  FBtnAutoPlay := CreateFlatButton(FPnlDeckTop, 'AUTO', 60, alLeft, @OnAutoPlayClick);
  FBtnAutoPlay.BorderSpacing.Around := 4;
  if FConfig.AutoPlayOnSelect then FBtnAutoPlay.Color := CLR_ROW_SELECTED;
  if FConfig.LoopPreview then FBtnLoop.Color := CLR_ROW_SELECTED;

  FLblVol := TLabel.Create(Self);
  FLblVol.Parent := FPnlDeckTop;
  FLblVol.Align := alLeft;
  FLblVol.Layout := tlCenter;
  FLblVol.BorderSpacing.Left := 10;
  FLblVol.BorderSpacing.Right := 4;
  FLblVol.Caption := 'Vol';
  FLblVol.Font.Color := CLR_TEXT_MUTED;
  FLblVol.Font.Style := [fsBold];

  FTrackVolume := TTrackBar.Create(Self);
  FTrackVolume.Parent := FPnlDeckTop;
  FTrackVolume.Align := alLeft;
  FTrackVolume.Width := 110;
  FTrackVolume.Min := 0;
  FTrackVolume.Max := 100;
  FTrackVolume.Position := Round(FConfig.Volume * 100);
  FTrackVolume.TickStyle := tsNone;
  FTrackVolume.OnChange := @OnVolumeChange;

  FBtnZoomFit := CreateFlatButton(FPnlDeckTop, 'FIT', 44, alRight, @OnZoomFitClick);
  FBtnZoomFit.BorderSpacing.Around := 4;
  FBtnZoomIn := CreateFlatButton(FPnlDeckTop, '+', 32, alRight, @OnZoomInClick);
  FBtnZoomIn.BorderSpacing.Around := 4;
  FBtnZoomOut := CreateFlatButton(FPnlDeckTop, '-', 32, alRight, @OnZoomOutClick);
  FBtnZoomOut.BorderSpacing.Around := 4;

  FPnlDeckBottom := TPanel.Create(Self);
  FPnlDeckBottom.Parent := FPnlDeck;
  FPnlDeckBottom.Align := alClient;
  FPnlDeckBottom.BevelOuter := bvNone;
  FPnlDeckBottom.Color := CLR_DECK_BG;

  FPnlDeckCover := TPanel.Create(Self);
  FPnlDeckCover.Parent := FPnlDeckBottom;
  FPnlDeckCover.Align := alLeft;
  FPnlDeckCover.Width := 96;
  FPnlDeckCover.BorderSpacing.Around := 4;
  FPnlDeckCover.BevelOuter := bvNone;
  FPnlDeckCover.Color := CLR_WAVEFORM_BG;

  FImgDeckCover := TImage.Create(Self);
  FImgDeckCover.Parent := FPnlDeckCover;
  FImgDeckCover.Align := alClient;
  FImgDeckCover.Proportional := True;
  FImgDeckCover.Center := True;

  FPnlTransport := TPanel.Create(Self);
  FPnlTransport.Parent := FPnlDeckBottom;
  FPnlTransport.Align := alLeft;
  FPnlTransport.Width := 116;
  FPnlTransport.BevelOuter := bvNone;
  FPnlTransport.Color := CLR_DECK_BG;

  FBtnPlayPause := TPanel.Create(Self);
  FBtnPlayPause.Parent := FPnlTransport;
  FBtnPlayPause.Left := 8;
  FBtnPlayPause.Top := 14;
  FBtnPlayPause.Width := 56;
  FBtnPlayPause.Height := 56;
  FBtnPlayPause.BevelOuter := bvNone;
  FBtnPlayPause.Color := CLR_ACCENT_CYAN;
  FBtnPlayPause.Font.Color := CLR_WAVEFORM_BG;
  FBtnPlayPause.Font.Size := 11;
  FBtnPlayPause.Font.Style := [fsBold];
  FBtnPlayPause.Caption := 'PLAY';
  FBtnPlayPause.Cursor := crHandPoint;
  FBtnPlayPause.OnClick := @OnPlayPauseClick;

  FBtnStop := TPanel.Create(Self);
  FBtnStop.Parent := FPnlTransport;
  FBtnStop.Left := 70;
  FBtnStop.Top := 14;
  FBtnStop.Width := 38;
  FBtnStop.Height := 56;
  FBtnStop.BevelOuter := bvNone;
  FBtnStop.Color := CLR_CARD_BG;
  FBtnStop.Font.Color := CLR_TEXT_PRIMARY;
  FBtnStop.Font.Size := 8;
  FBtnStop.Font.Style := [fsBold];
  FBtnStop.Caption := 'STOP';
  FBtnStop.Cursor := crHandPoint;
  FBtnStop.OnClick := @OnStopClick;

  FWaveform := TWaveformControl.Create(Self);
  FWaveform.Parent := FPnlDeckBottom;
  FWaveform.Align := alClient;
  FWaveform.BorderSpacing.Around := 6;
  FWaveform.OnSeek := @OnWaveformSeek;

  // 6. Main Body (Browser Tree + Right Inspector)
  FPnlBody := TPanel.Create(Self);
  FPnlBody.Parent := Self;
  FPnlBody.Align := alClient;
  FPnlBody.BevelOuter := bvNone;
  FPnlBody.Color := CLR_BROWSER_BG;

  FPnlInspector := TPanel.Create(Self);
  FPnlInspector.Parent := FPnlBody;
  FPnlInspector.Align := alRight;
  FPnlInspector.Width := 284;
  FPnlInspector.BevelOuter := bvNone;
  FPnlInspector.Color := CLR_TOOLBAR_BG;
  FPnlInspector.Visible := FConfig.ShowRightInspector;

  FSplitterRight := TSplitter.Create(Self);
  FSplitterRight.Parent := FPnlBody;
  FSplitterRight.Align := alRight;
  FSplitterRight.Width := 4;
  FSplitterRight.Visible := FConfig.ShowRightInspector;

  FPnlInspectorCoverFrame := TPanel.Create(Self);
  FPnlInspectorCoverFrame.Parent := FPnlInspector;
  FPnlInspectorCoverFrame.Left := 14;
  FPnlInspectorCoverFrame.Top := 14;
  FPnlInspectorCoverFrame.Width := 256;
  FPnlInspectorCoverFrame.Height := 196;
  FPnlInspectorCoverFrame.BevelOuter := bvNone;
  FPnlInspectorCoverFrame.Color := CLR_WAVEFORM_BG;

  FImgInspectorCover := TImage.Create(Self);
  FImgInspectorCover.Parent := FPnlInspectorCoverFrame;
  FImgInspectorCover.Align := alClient;
  FImgInspectorCover.Proportional := True;
  FImgInspectorCover.Center := True;

  FLblInspName := TLabel.Create(Self);
  FLblInspName.Parent := FPnlInspector;
  FLblInspName.Left := 14; FLblInspName.Top := 218; FLblInspName.Width := 256;
  FLblInspName.WordWrap := True;
  FLblInspName.Caption := 'No sample selected';
  FLblInspName.Font.Style := [fsBold];

  FLblInspSpecs := TLabel.Create(Self);
  FLblInspSpecs.Parent := FPnlInspector;
  FLblInspSpecs.Left := 14; FLblInspSpecs.Top := 252; FLblInspSpecs.Width := 256;
  FLblInspSpecs.Font.Color := CLR_TEXT_MUTED;
  FLblInspSpecs.Caption := '';

  Lbl := TLabel.Create(Self); Lbl.Parent := FPnlInspector;
  Lbl.Left := 14; Lbl.Top := 280; Lbl.Caption := 'Genre:';
  FEdInspGenre := TEdit.Create(Self); FEdInspGenre.Parent := FPnlInspector;
  FEdInspGenre.Left := 96; FEdInspGenre.Top := 277; FEdInspGenre.Width := 174;

  Lbl := TLabel.Create(Self); Lbl.Parent := FPnlInspector;
  Lbl.Left := 14; Lbl.Top := 310; Lbl.Caption := 'Instrument:';
  FEdInspInst := TEdit.Create(Self); FEdInspInst.Parent := FPnlInspector;
  FEdInspInst.Left := 96; FEdInspInst.Top := 307; FEdInspInst.Width := 174;

  Lbl := TLabel.Create(Self); Lbl.Parent := FPnlInspector;
  Lbl.Left := 14; Lbl.Top := 340; Lbl.Caption := 'Key:';
  FEdInspKey := TEdit.Create(Self); FEdInspKey.Parent := FPnlInspector;
  FEdInspKey.Left := 96; FEdInspKey.Top := 337; FEdInspKey.Width := 76;

  Lbl := TLabel.Create(Self); Lbl.Parent := FPnlInspector;
  Lbl.Left := 178; Lbl.Top := 340; Lbl.Caption := 'BPM:';
  FEdInspBpm := TEdit.Create(Self); FEdInspBpm.Parent := FPnlInspector;
  FEdInspBpm.Left := 214; FEdInspBpm.Top := 337; FEdInspBpm.Width := 56;

  Lbl := TLabel.Create(Self); Lbl.Parent := FPnlInspector;
  Lbl.Left := 14; Lbl.Top := 370; Lbl.Caption := 'Type:';
  FCbInspType := TComboBox.Create(Self); FCbInspType.Parent := FPnlInspector;
  FCbInspType.Left := 96; FCbInspType.Top := 367; FCbInspType.Width := 174;
  FCbInspType.Style := csDropDownList;
  FCbInspType.Items.Add('Unknown');
  FCbInspType.Items.Add('Loop');
  FCbInspType.Items.Add('One-Shot');

  Lbl := TLabel.Create(Self); Lbl.Parent := FPnlInspector;
  Lbl.Left := 14; Lbl.Top := 400; Lbl.Caption := 'Tags:';
  FEdInspTags := TEdit.Create(Self); FEdInspTags.Parent := FPnlInspector;
  FEdInspTags.Left := 96; FEdInspTags.Top := 397; FEdInspTags.Width := 174;

  FLblInspCatalogs := TLabel.Create(Self);
  FLblInspCatalogs.Parent := FPnlInspector;
  FLblInspCatalogs.Left := 14; FLblInspCatalogs.Top := 430; FLblInspCatalogs.Width := 256;
  FLblInspCatalogs.WordWrap := True;
  FLblInspCatalogs.Font.Color := CLR_ACCENT_CYAN;
  FLblInspCatalogs.Caption := 'Catalogs: -';

  FBtnInspSave := TButton.Create(Self);
  FBtnInspSave.Parent := FPnlInspector;
  FBtnInspSave.Left := 14; FBtnInspSave.Top := 468; FBtnInspSave.Width := 122;
  FBtnInspSave.Caption := 'Save Tags';
  FBtnInspSave.OnClick := @OnInspSaveClick;

  FBtnInspSimilar := TButton.Create(Self);
  FBtnInspSimilar.Parent := FPnlInspector;
  FBtnInspSimilar.Left := 144; FBtnInspSimilar.Top := 468; FBtnInspSimilar.Width := 126;
  FBtnInspSimilar.Caption := 'Find Similar';
  FBtnInspSimilar.OnClick := @OnFindSimilarClick;

  // VirtualStringTree Browser
  FTree := TVirtualStringTree.Create(Self);
  FTree.Parent := FPnlBody;
  FTree.Align := alClient;
  FTree.Color := CLR_BROWSER_BG;
  FTree.Font.Color := CLR_TEXT_PRIMARY;
  FTree.DefaultNodeHeight := 24;
  FTree.Header.Height := 26;
  FTree.Header.Options := [hoColumnResize, hoVisible, hoDblClickResize, hoHotTrack, hoShowSortGlyphs];
  FTree.Header.SortColumn := NoColumn;
  FTree.TreeOptions.PaintOptions := [toShowButtons, toShowRoot, toShowTreeLines, toThemeAware, toFullVertGridLines];
  FTree.TreeOptions.SelectionOptions := [toFullRowSelect];
  FTree.Colors.FocusedSelectionColor := CLR_ROW_SELECTED;
  FTree.Colors.UnfocusedSelectionColor := CLR_ROW_SELECTED;
  FTree.Colors.FocusedSelectionBorderColor := CLR_ACCENT_CYAN;
  FTree.Colors.GridLineColor := CLR_BORDER;
  FTree.Colors.TreeLineColor := CLR_TEXT_MUTED;

  Col := FTree.Header.Columns.Add; Col.Text := 'NAME'; Col.Width := 290;
  Col := FTree.Header.Columns.Add; Col.Text := 'PATH'; Col.Width := 310;
  Col := FTree.Header.Columns.Add; Col.Text := 'CATALOG'; Col.Width := 130;
  Col := FTree.Header.Columns.Add; Col.Text := 'TYPE'; Col.Width := 78;
  Col := FTree.Header.Columns.Add; Col.Text := 'GENRE'; Col.Width := 90;
  Col := FTree.Header.Columns.Add; Col.Text := 'INSTRUMENT'; Col.Width := 92;
  Col := FTree.Header.Columns.Add; Col.Text := 'KEY'; Col.Width := 72;
  Col := FTree.Header.Columns.Add; Col.Text := 'BPM'; Col.Width := 54;
  Col := FTree.Header.Columns.Add; Col.Text := 'TIME'; Col.Width := 64;
  Col := FTree.Header.Columns.Add; Col.Text := 'TAGS'; Col.Width := 130;

  FTree.OnGetNodeDataSize := @TreeGetNodeDataSize;
  FTree.OnFreeNode := @TreeFreeNode;
  FTree.OnGetText := @TreeGetText;
  FTree.OnBeforeCellPaint := @TreeBeforeCellPaint;
  FTree.OnPaintText := @TreePaintText;
  FTree.OnChange := @TreeChange;
  FTree.OnDblClick := @TreeDblClick;
  FTree.OnContextPopup := @TreeContextPopup;
  FTree.OnHeaderClick := @TreeHeaderClick;
  FTree.OnCompareNodes := @TreeCompareNodes;

  FTreeContextMenu := TPopupMenu.Create(Self);

  FMenuResyncFolder := TMenuItem.Create(FTreeContextMenu);
  FMenuResyncFolder.Caption := 'Resync Folder';
  FMenuResyncFolder.OnClick := @OnResyncFolderMenuClick;
  FTreeContextMenu.Items.Add(FMenuResyncFolder);

  FMenuResyncSep := TMenuItem.Create(FTreeContextMenu);
  FMenuResyncSep.Caption := '-';
  FTreeContextMenu.Items.Add(FMenuResyncSep);

  FMenuShowInExplorer := TMenuItem.Create(FTreeContextMenu);
  FMenuShowInExplorer.Caption := 'Show in File Explorer';
  FMenuShowInExplorer.OnClick := @OnShowInExplorerMenuClick;
  FTreeContextMenu.Items.Add(FMenuShowInExplorer);

  FMenuCopyPath := TMenuItem.Create(FTreeContextMenu);
  FMenuCopyPath.Caption := 'Copy File Path';
  FMenuCopyPath.OnClick := @OnCopyPathMenuClick;
  FTreeContextMenu.Items.Add(FMenuCopyPath);

  FMenuRemoveFromLibrary := TMenuItem.Create(FTreeContextMenu);
  FMenuRemoveFromLibrary.Caption := 'Remove from library';
  FMenuRemoveFromLibrary.OnClick := @OnRemoveFromLibraryMenuClick;
  FTreeContextMenu.Items.Add(FMenuRemoveFromLibrary);
end;

procedure TMainForm.ApplyCurrentTheme;
var
  I: Integer;
begin
  ApplyTheme(FConfig.ThemeMode);
  EnableWinDarkTitleBar(Handle, IsCurrentThemeDark);

  Color := CLR_BROWSER_BG;
  Font.Color := CLR_TEXT_PRIMARY;

  FPnlHeader.Color := CLR_HEADER_BG;
  FLblLogo.Font.Color := CLR_TEXT_BRIGHT;
  FPnlSearchBox.Color := CLR_TOOLBAR_BG;
  FEdGlobalSearch.Color := CLR_TOOLBAR_BG;
  if FSimilarDisplayActive then
  begin
    FEdGlobalSearch.Font.Color := CLR_ACCENT_CYAN;
    FBtnClearGlobal.Font.Color := CLR_ACCENT_CYAN;
  end
  else
  begin
    FEdGlobalSearch.Font.Color := CLR_TEXT_PRIMARY;
    FBtnClearGlobal.Font.Color := CLR_TEXT_MUTED;
  end;
  FLblCount.Font.Color := CLR_ACCENT_CYAN;

  FBtnSettings.Color := CLR_CARD_BG; FBtnSettings.Font.Color := CLR_TEXT_PRIMARY;
  FBtnCatalogRules.Color := CLR_CARD_BG; FBtnCatalogRules.Font.Color := CLR_TEXT_PRIMARY;
  FBtnResyncAll.Color := CLR_CARD_BG; FBtnResyncAll.Font.Color := CLR_TEXT_PRIMARY;

  FFilterBar.ApplyCurrentTheme;

  FPnlSubBar.Color := CLR_TOOLBAR_BG;
  if FViewMode = bvmAllSamples then
  begin
    FBtnTabAll.Color := CLR_ROW_SELECTED;
    FBtnTabLibrary.Color := CLR_CARD_BG;
  end
  else
  begin
    FBtnTabLibrary.Color := CLR_ROW_SELECTED;
    FBtnTabAll.Color := CLR_CARD_BG;
  end;
  FBtnTabAll.Font.Color := CLR_TEXT_PRIMARY;
  FBtnTabLibrary.Font.Color := CLR_TEXT_PRIMARY;
  FPnlLibFilterBox.Color := CLR_WAVEFORM_BG;
  FEdLibFilter.Color := CLR_WAVEFORM_BG;
  FEdLibFilter.Font.Color := CLR_TEXT_PRIMARY;
  FBtnToggleInspector.Color := CLR_CARD_BG; FBtnToggleInspector.Font.Color := CLR_TEXT_PRIMARY;
  FBtnTagAll.Color := CLR_CARD_BG; FBtnTagAll.Font.Color := CLR_TEXT_PRIMARY;
  FBtnFindSimilar.Color := CLR_CARD_BG; FBtnFindSimilar.Font.Color := CLR_TEXT_PRIMARY;
  FBtnAddSamples.Color := CLR_ACCENT_BLUE; FBtnAddSamples.Font.Color := clWhite;

  FPnlBody.Color := CLR_BROWSER_BG;
  FPnlInspector.Color := CLR_TOOLBAR_BG;
  FPnlInspectorCoverFrame.Color := CLR_WAVEFORM_BG;
  FLblInspName.Font.Color := CLR_TEXT_PRIMARY;
  FLblInspSpecs.Font.Color := CLR_TEXT_MUTED;
  FLblInspCatalogs.Font.Color := CLR_ACCENT_CYAN;
  for I := 0 to FPnlInspector.ControlCount - 1 do
    if (FPnlInspector.Controls[I] is TLabel) and
       (FPnlInspector.Controls[I] <> FLblInspSpecs) and
       (FPnlInspector.Controls[I] <> FLblInspCatalogs) then
      TLabel(FPnlInspector.Controls[I]).Font.Color := CLR_TEXT_PRIMARY;

  FTree.Color := CLR_BROWSER_BG;
  FTree.Font.Color := CLR_TEXT_PRIMARY;
  FTree.Colors.FocusedSelectionColor := CLR_ROW_SELECTED;
  FTree.Colors.UnfocusedSelectionColor := CLR_ROW_SELECTED;
  FTree.Colors.FocusedSelectionBorderColor := CLR_ACCENT_CYAN;
  FTree.Colors.GridLineColor := CLR_BORDER;
  FTree.Colors.TreeLineColor := CLR_TEXT_MUTED;
  FTree.Invalidate;

  FPnlDeck.Color := CLR_DECK_BG;
  FPnlDeckTop.Color := CLR_TOOLBAR_BG;
  FPnlDeckBottom.Color := CLR_DECK_BG;
  FPnlDeckCover.Color := CLR_WAVEFORM_BG;
  FPnlTransport.Color := CLR_DECK_BG;
  FLblDeckBpm.Font.Color := CLR_TEXT_PRIMARY;
  FLblVol.Font.Color := CLR_TEXT_MUTED;

  FBtnRateHalf.Color := CLR_CARD_BG; FBtnRateHalf.Font.Color := CLR_TEXT_PRIMARY;
  FBtnRateNormal.Color := CLR_CARD_BG; FBtnRateNormal.Font.Color := CLR_TEXT_PRIMARY;
  FBtnRateDouble.Color := CLR_CARD_BG; FBtnRateDouble.Font.Color := CLR_TEXT_PRIMARY;
  if FAudio <> nil then
  begin
    if FAudio.GetPlaybackRate < 0.75 then FBtnRateHalf.Color := CLR_ROW_SELECTED
    else if FAudio.GetPlaybackRate > 1.5 then FBtnRateDouble.Color := CLR_ROW_SELECTED
    else FBtnRateNormal.Color := CLR_ROW_SELECTED;
  end
  else
    FBtnRateNormal.Color := CLR_ROW_SELECTED;

  if FConfig.LoopPreview then FBtnLoop.Color := CLR_ROW_SELECTED else FBtnLoop.Color := CLR_CARD_BG;
  FBtnLoop.Font.Color := CLR_TEXT_PRIMARY;
  if FConfig.AutoPlayOnSelect then FBtnAutoPlay.Color := CLR_ROW_SELECTED else FBtnAutoPlay.Color := CLR_CARD_BG;
  FBtnAutoPlay.Font.Color := CLR_TEXT_PRIMARY;

  FBtnZoomOut.Color := CLR_CARD_BG; FBtnZoomOut.Font.Color := CLR_TEXT_PRIMARY;
  FBtnZoomIn.Color := CLR_CARD_BG; FBtnZoomIn.Font.Color := CLR_TEXT_PRIMARY;
  FBtnZoomFit.Color := CLR_CARD_BG; FBtnZoomFit.Font.Color := CLR_TEXT_PRIMARY;

  FBtnPlayPause.Color := CLR_ACCENT_CYAN;
  if IsCurrentThemeDark then
    FBtnPlayPause.Font.Color := CLR_WAVEFORM_BG
  else
    FBtnPlayPause.Font.Color := clWhite;
  FBtnStop.Color := CLR_CARD_BG; FBtnStop.Font.Color := CLR_TEXT_PRIMARY;

  FWaveform.ApplyCurrentTheme;

  FPnlStatusBar.Color := CLR_WAVEFORM_BG;
  FLblImportStatus.Font.Color := CLR_TEXT_MUTED;
  FLblEngineStatus.Font.Color := CLR_TEXT_MUTED;
  Invalidate;
end;

procedure TMainForm.InitDatabase;
begin
  try
    FDb.Open(FConfig.ResolveDatabasePath, FConfig.Vec0DllPath);
    RefreshFacetsAndCount;
  except
    on E: Exception do
      ShowMessage('Database Error: ' + E.Message);
  end;
end;

procedure TMainForm.RefreshFacetsAndCount;
var
  Facets: TFacetLists;
begin
  Facets.Genres := TStringList.Create;
  Facets.Instruments := TStringList.Create;
  Facets.Keys := TStringList.Create;
  Facets.Catalogs := TStringList.Create;
  Facets.Formats := TStringList.Create;
  try
    FRepo.GetFacetLists(Facets);
    FFilterBar.UpdateFacets(Facets);
  finally
    Facets.Genres.Free;
    Facets.Instruments.Free;
    Facets.Keys.Free;
    Facets.Catalogs.Free;
    Facets.Formats.Free;
  end;
  FLblCount.Caption := IntToStr(FRepo.GetSampleCount) + ' samples';
end;

procedure TMainForm.RefreshBrowser;
var
  F: TSearchFilter;
  HasQueryOrFacet: Boolean;
begin
  F := FFilterBar.Filter;
  if F.SearchMode = smSimilarAudio then
    F.QueryText := ''
  else
    F.QueryText := Trim(FEdGlobalSearch.Text);
  F.LibraryFilterText := Trim(FEdLibFilter.Text);
  HasQueryOrFacet := (F.QueryText <> '') or (F.LibraryFilterText <> '') or
    (F.Genre <> '') or (F.Instrument <> '') or (F.MusicalKey <> '') or
    (F.SampleType <> '') or (F.FileExt <> '') or (F.CatalogName <> '') or
    (F.BpmMin > 0) or (F.BpmMax > 0) or F.DuplicatesOnly or
    (F.SearchMode = smSimilarAudio);

  if (FViewMode = bvmLibraryFolders) and (not HasQueryOrFacet) then
  begin
    RetireActiveSearchThread;
    if FSearchTitleStatus <> '' then
    begin
      FSearchTitleStatus := '';
      UpdateWindowTitle;
    end;
    PopulateFolderTree;
  end
  else
    PopulateFlatSampleList;
end;

procedure TMainForm.PopulateFolderTree;
var
  Folders: TFolderArray;
  Samples: TSampleArray;
  FolderNodes: array of PVirtualNode;
  I, J: Integer;
  ParentNode, NewNode, LastFolderNode: PVirtualNode;
  LastFolderId: Int64;
  Data: PTreeNodeData;
  F: TSearchFilter;

  function FindFolderNode(FolderId: Int64): PVirtualNode;
  var
    K: Integer;
  begin
    if (FolderId = LastFolderId) and (LastFolderNode <> nil) then
    begin
      Result := LastFolderNode;
      Exit;
    end;
    Result := nil;
    for K := 0 to High(Folders) do
      if Folders[K].Id = FolderId then
      begin
        Result := FolderNodes[K];
        LastFolderId := FolderId;
        LastFolderNode := Result;
        Exit;
      end;
  end;

begin
  LastFolderId := -1;
  LastFolderNode := nil;
  FTree.BeginUpdate;
  try
    FTree.Clear;
    Folders := FRepo.GetFolderTree;
    SetLength(FolderNodes, Length(Folders));

    for I := 0 to High(Folders) do
    begin
      if Folders[I].ParentId > 0 then
        ParentNode := FindFolderNode(Folders[I].ParentId)
      else
        ParentNode := nil;

      NewNode := FTree.AddChild(ParentNode);
      FolderNodes[I] := NewNode;
      Data := FTree.GetNodeData(NewNode);
      Data^.Kind := nkFolder;
      Data^.OfflineState := osUnknown;
      Data^.Folder := Folders[I];
    end;

    F := DefaultSearchFilter;
    F.SearchMode := smKeyword;
    F.Limit := 0; // no cap: load all samples into folder tree
    Samples := FRepo.SearchSamples(F);
    for J := 0 to High(Samples) do
    begin
      ParentNode := FindFolderNode(Samples[J].FolderId);
      NewNode := FTree.AddChild(ParentNode);
      Data := FTree.GetNodeData(NewNode);
      Data^.Kind := nkSample;
      Data^.OfflineState := osUnknown;
      Data^.Sample := Samples[J];
    end;

    if FTree.Header.SortColumn <> NoColumn then
      FTree.SortTree(FTree.Header.SortColumn, FTree.Header.SortDirection);
  finally
    FTree.EndUpdate;
  end;
end;

function TMainForm.IsDuplicateSearchFilter(const F: TSearchFilter): Boolean;
var
  LowerQ: string;
begin
  if F.DuplicatesOnly then
  begin
    Result := True;
    Exit;
  end;
  LowerQ := LowerCase(Trim(F.QueryText));
  Result := (LowerQ = 'dup') or (LowerQ = 'duplicate') or (LowerQ = 'duplicates') or
            (Copy(LowerQ, 1, 4) = 'dup:') or
            (Copy(LowerQ, 1, 10) = 'duplicate:') or
            (Copy(LowerQ, 1, 11) = 'duplicates:');
end;

procedure TMainForm.RetireActiveSearchThread;
begin
  if FSearchThread <> nil then
  begin
    FSearchThread.Terminate;
    FOldSearchThreads.Add(FSearchThread);
    FSearchThread := nil;
  end;
end;

procedure TMainForm.ReapOldSearchThreads(WaitAll: Boolean);
var
  I: Integer;
  T: TSearchWorker;
  Dummy: TSearchWorkerResult;
begin
  for I := FOldSearchThreads.Count - 1 downto 0 do
  begin
    T := TSearchWorker(FOldSearchThreads[I]);
    if WaitAll then
    begin
      T.Terminate;
      T.WaitFor;
      T.Free;
      FOldSearchThreads.Delete(I);
    end
    else if T.TryGetResult(Dummy) then
    begin
      T.WaitFor;
      T.Free;
      FOldSearchThreads.Delete(I);
    end;
  end;
end;

procedure TMainForm.RenderFlatSamples(const Samples: TSampleArray);
var
  I: Integer;
  NewNode: PVirtualNode;
  Data: PTreeNodeData;
begin
  FTree.BeginUpdate;
  try
    FTree.Clear;
    for I := 0 to High(Samples) do
    begin
      NewNode := FTree.AddChild(nil);
      Data := FTree.GetNodeData(NewNode);
      Data^.Kind := nkSample;
      Data^.OfflineState := osUnknown;
      Data^.Sample := Samples[I];
    end;

    if FTree.Header.SortColumn <> NoColumn then
      FTree.SortTree(FTree.Header.SortColumn, FTree.Header.SortDirection);
  finally
    FTree.EndUpdate;
  end;
end;

procedure TMainForm.PollSearchWorker;
var
  Res: TSearchWorkerResult;
begin
  ReapOldSearchThreads(False);
  if FSearchThread = nil then Exit;
  if not FSearchThread.TryGetResult(Res) then Exit;

  FSearchThread.WaitFor;
  FreeAndNil(FSearchThread);

  if Res.Generation <> FSearchGen then Exit;

  FSearchTitleStatus := '';
  UpdateWindowTitle;

  if Res.ErrorMessage <> '' then
  begin
    if FImportWorker = nil then
      FLblImportStatus.Caption := 'Search error: ' + Res.ErrorMessage;
    Exit;
  end;

  RenderFlatSamples(Res.Samples);
  if FImportWorker = nil then
  begin
    if Res.IsDuplicates then
      FLblImportStatus.Caption := Format('Found %d duplicate sample(s).', [Length(Res.Samples)])
    else
      FLblImportStatus.Caption := Format('Found %d sample(s).', [Length(Res.Samples)]);
  end;
end;

procedure TMainForm.PopulateFlatSampleList;
var
  F: TSearchFilter;
  Samples: TSampleArray;
  IsDup: Boolean;
begin
  F := FFilterBar.Filter;
  if F.SearchMode = smSimilarAudio then
    F.QueryText := ''
  else
    F.QueryText := Trim(FEdGlobalSearch.Text);
  F.LibraryFilterText := Trim(FEdLibFilter.Text);
  F.Limit := 3000;

  RetireActiveSearchThread;
  IsDup := IsDuplicateSearchFilter(F);

  if IsDup then
  begin
    Inc(FSearchGen);
    FSearchTitleStatus := 'Searching...';
    UpdateWindowTitle;
    if FImportWorker = nil then
      FLblImportStatus.Caption := 'Searching duplicates...';
    FSearchThread := TSearchWorker.Create(FRepo, FSearchGen, F, True);
    FSearchThread.Start;
    Exit;
  end;

  if FSearchTitleStatus <> '' then
  begin
    FSearchTitleStatus := '';
    UpdateWindowTitle;
  end;

  Samples := FRepo.SearchSamples(F);
  RenderFlatSamples(Samples);
end;

procedure TMainForm.LoadCoverImage(const CoverPath: string);
begin
  if SameText(CoverPath, FLastLoadedCover) then
    Exit;
  FLastLoadedCover := CoverPath;

  if (CoverPath <> '') and FileExists(CoverPath) then
  begin
    try
      FImgDeckCover.Picture.LoadFromFile(CoverPath);
      FImgInspectorCover.Picture.Assign(FImgDeckCover.Picture);
      Exit;
    except
    end;
  end;
  FImgDeckCover.Picture.Clear;
  FImgInspectorCover.Picture.Clear;
end;

procedure TMainForm.RetireActivePreviewThread;
begin
  if FPreviewThread <> nil then
  begin
    FPreviewThread.Terminate;
    FOldPreviewThreads.Add(FPreviewThread);
    FPreviewThread := nil;
  end;
end;

procedure TMainForm.ReapOldPreviewThreads(WaitAll: Boolean);
var
  I: Integer;
  T: TPreviewLoadThread;
  Dummy: TPreviewLoadResult;
begin
  for I := FOldPreviewThreads.Count - 1 downto 0 do
  begin
    T := TPreviewLoadThread(FOldPreviewThreads[I]);
    if WaitAll then
    begin
      T.Terminate;
      T.WaitFor;
      T.Free;
      FOldPreviewThreads.Delete(I);
    end
    else if T.TryGetResult(Dummy) then
    begin
      T.WaitFor;
      T.Free;
      FOldPreviewThreads.Delete(I);
    end;
  end;
end;

procedure TMainForm.MarkSampleOfflineInTree(SampleId: Int64);
var
  Node: PVirtualNode;
  Data: PTreeNodeData;
begin
  Node := FTree.GetFirst;
  while Node <> nil do
  begin
    Data := FTree.GetNodeData(Node);
    if (Data^.Kind = nkSample) and (Data^.Sample.Id = SampleId) then
    begin
      Data^.OfflineState := osOffline;
      Data^.Sample.IsOffline := True;
    end;
    Node := FTree.GetNext(Node);
  end;
  FTree.Invalidate;
end;

procedure TMainForm.SelectAndLoadSample(const Sample: TSampleItem; AutoPlay: Boolean);
var
  BpmStr, KeyStr: string;
begin
  FCurrentSample := Sample;
  FHasCurrentSample := True;

  LoadCoverImage(Sample.CoverPath);

  FLblInspName.Caption := Sample.FileName;
  FLblInspSpecs.Caption := Format('%s | %d Hz | %d-bit | %d ch | %s',
    [UpperCase(Sample.FileExt), Sample.SampleRate, Sample.BitDepth,
     Sample.Channels, FormatDurationMs(Sample.DurationMs)]);
  FEdInspGenre.Text := Sample.Genre;
  FEdInspInst.Text := Sample.Instrument;
  FEdInspKey.Text := Sample.MusicalKey;
  if Sample.BPM > 0 then
    FEdInspBpm.Text := Format('%.0f', [Sample.BPM])
  else
    FEdInspBpm.Text := '';
  case Sample.SampleType of
    stLoop: FCbInspType.ItemIndex := 1;
    stOneShot: FCbInspType.ItemIndex := 2;
  else
    FCbInspType.ItemIndex := 0;
  end;
  FEdInspTags.Text := Sample.Tags;
  if Sample.CatalogNames <> '' then
    FLblInspCatalogs.Caption := 'Catalogs: ' + Sample.CatalogNames
  else
    FLblInspCatalogs.Caption := 'Catalogs: -';

  if Sample.BPM > 0 then
    BpmStr := Format('%.0f', [Sample.BPM])
  else
    BpmStr := '--';
  if Sample.MusicalKey <> '' then
    KeyStr := Sample.MusicalKey
  else
    KeyStr := '--';
  FLblDeckBpm.Caption := Format('BPM: %s   KEY: %s', [BpmStr, KeyStr]);

  // Stop previous preview & start threaded background preview load
  FAudio.Stop;
  UpdateTransportButtons;
  RetireActivePreviewThread;

  Inc(FPreviewGen);
  FPreviewTitleStatus := 'Loading: ' + Sample.FileName;
  UpdateWindowTitle;
  if FImportWorker = nil then
    FLblImportStatus.Caption := 'Loading preview: ' + Sample.FileName + '...';

  FPreviewThread := TPreviewLoadThread.Create(
    FRepo, FPreviewGen, Sample, AutoPlay, FAudio.GetBackendKind = abBASS);
  FPreviewThread.Start;
end;

procedure TMainForm.PollPreviewLoader;
var
  Res: TPreviewLoadResult;
  LoadedOk: Boolean;
begin
  ReapOldPreviewThreads(False);
  if FPreviewThread = nil then Exit;
  if not FPreviewThread.TryGetResult(Res) then Exit;

  FPreviewThread.WaitFor;
  FreeAndNil(FPreviewThread);

  // Ignore if superseded by a newer selection
  if Res.Generation <> FPreviewGen then Exit;

  FPreviewTitleStatus := '';
  UpdateWindowTitle;

  FWaveform.SetWaveform(Res.Peaks, FCurrentSample.DurationMs);

  LoadedOk := False;
  if not Res.FileError then
  begin
    if Res.HasWavMemory then
      LoadedOk := FAudio.LoadWavFromMemory(Res.FullPath, Res.WavInfo, Res.PcmBytes)
    else
      LoadedOk := FAudio.LoadFile(Res.FullPath);
  end;

  if not LoadedOk then
  begin
    MarkSampleOfflineInTree(Res.SampleId);
    FLblInspSpecs.Caption := '[Offline / cannot open file] ' + FLblInspSpecs.Caption;
    if FImportWorker = nil then
      FLblImportStatus.Caption := 'Offline or error opening: ' + Res.FileName;
  end
  else
  begin
    if Res.AutoPlay then
      FAudio.Play;
    if FImportWorker = nil then
      FLblImportStatus.Caption := 'Ready';
  end;
  UpdateTransportButtons;
end;

procedure TMainForm.UpdateTransportButtons;
begin
  if FAudio.IsPlaying then
    FBtnPlayPause.Caption := 'PAUSE'
  else
    FBtnPlayPause.Caption := 'PLAY';
end;

procedure TMainForm.StartImportPaths(const Paths: TStrings);
var
  I: Integer;
  Targets: TImportTargetArray;
begin
  if Paths.Count = 0 then Exit;
  SetLength(Targets, Paths.Count);
  for I := 0 to Paths.Count - 1 do
  begin
    Targets[I].DiskPath := Paths[I];
    Targets[I].ParentFolderId := 0;
    Targets[I].RootName := '';
    Targets[I].StopRootPath := '';
    Targets[I].VirtualParent := '';
    Targets[I].PruneMissing := False;
  end;
  StartImportTargets(Targets, False);
end;

function TMainForm.QueuedTargetCount: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(FImportQueue) do
    Result := Result + Length(FImportQueue[I].Targets);
end;

procedure TMainForm.LaunchImportWorker(const Targets: TImportTargetArray;
  IsResync: Boolean);
var
  QCount: Integer;
  QSuffix: string;
begin
  FLastSeenFolderGen := 0;
  FLastLiveRefreshTick := GetTickCount64;
  QCount := QueuedTargetCount;
  if QCount > 0 then
    QSuffix := Format(' (+%d queued)', [QCount])
  else
    QSuffix := '';

  if IsResync then
  begin
    FLblImportStatus.Caption := 'Resyncing folders in background' + QSuffix + '...';
    FImportTitleStatus := 'Resyncing...' + QSuffix;
  end
  else
  begin
    FLblImportStatus.Caption := 'Scanning & indexing samples in background' + QSuffix + '...';
    FImportTitleStatus := 'Scanning...' + QSuffix;
  end;
  UpdateWindowTitle;

  FBtnResyncAll.Caption := 'Syncing...';
  FBtnResyncAll.Enabled := False;

  FImportWorker := TImportWorker.CreateTargets(FDb, Targets,
    FConfig.AutoCatalogFromRootFolder, IsResync);
  FImportWorker.Start;
  FImportTimer.Enabled := True;
end;

function TMainForm.StartNextQueuedImport: Boolean;
var
  NextJob: TQueuedImportJob;
  I, N: Integer;
begin
  Result := False;
  N := Length(FImportQueue);
  if N = 0 then Exit;

  NextJob := FImportQueue[0];
  for I := 1 to N - 1 do
    FImportQueue[I - 1] := FImportQueue[I];
  SetLength(FImportQueue, N - 1);

  LaunchImportWorker(NextJob.Targets, NextJob.IsResync);
  Result := True;
end;

procedure TMainForm.StartImportTargets(const Targets: TImportTargetArray;
  IsResync: Boolean);
var
  N, QCount: Integer;
begin
  if Length(Targets) = 0 then Exit;
  if FImportWorker <> nil then
  begin
    // Queue new drops / resync requests instead of discarding them
    N := Length(FImportQueue);
    SetLength(FImportQueue, N + 1);
    FImportQueue[N].Targets := Copy(Targets, 0, Length(Targets));
    FImportQueue[N].IsResync := IsResync;

    QCount := QueuedTargetCount;
    FLblImportStatus.Caption := Format('Added %d item(s) to import queue (%d queued).',
      [Length(Targets), QCount]);
    Exit;
  end;

  LaunchImportWorker(Targets, IsResync);
end;

procedure TMainForm.OnImportTimerTick(Sender: TObject);
const
  LIVE_REFRESH_INTERVAL_MS = 1500;
var
  P: TImportProgress;
  DoneCnt, Pct, QCount: Integer;
  QSuffix: string;
  NowTick: QWord;
begin
  if FImportWorker = nil then
  begin
    if not StartNextQueuedImport then
      FImportTimer.Enabled := False;
    Exit;
  end;

  P := FImportWorker.GetProgressSnapshot;
  NowTick := GetTickCount64;

  // Throttle live UI refreshes during large imports so the UI stays responsive
  if (P.CompletedFolderGen > FLastSeenFolderGen) and
     (NowTick - FLastLiveRefreshTick >= LIVE_REFRESH_INTERVAL_MS) then
  begin
    FLastSeenFolderGen := P.CompletedFolderGen;
    FLastLiveRefreshTick := NowTick;
    RefreshFacetsAndCount;
    RefreshBrowser;
  end;

  QCount := QueuedTargetCount;
  if QCount > 0 then
    QSuffix := Format(' (+%d queued)', [QCount])
  else
    QSuffix := '';

  if not P.Finished then
  begin
    if (P.StatusText = 'Importing samples...') and (P.TotalFiles > 0) then
    begin
      DoneCnt := P.ImportedCount + P.SkippedCount;
      Pct := Round((DoneCnt * 100.0) / P.TotalFiles);
      if Pct > 100 then Pct := 100;
      FImportTitleStatus := Format('Importing %d%%%s', [Pct, QSuffix]);
      FLblImportStatus.Caption := Format('Importing %d%% (%d / %d)%s: %s',
        [Pct, DoneCnt, P.TotalFiles, QSuffix, P.CurrentFile]);
    end
    else
    begin
      FImportTitleStatus := 'Scanning...' + QSuffix;
      FLblImportStatus.Caption := Format('%s (%d files found)%s',
        [P.StatusText, P.TotalFiles, QSuffix]);
    end;
    UpdateWindowTitle;
    Exit;
  end;

  FImportWorker.WaitFor;
  FreeAndNil(FImportWorker);

  RefreshFacetsAndCount;
  RefreshBrowser;
  FLastLiveRefreshTick := GetTickCount64;

  // Immediately start next queued import batch if any
  if StartNextQueuedImport then
    Exit;

  FImportTimer.Enabled := False;
  FImportTitleStatus := '';
  UpdateWindowTitle;

  FBtnResyncAll.Caption := 'Resync All';
  FBtnResyncAll.Enabled := True;
  FLblImportStatus.Caption := P.StatusText;
end;

procedure TMainForm.DoDeferredImport(Data: PtrInt);
var
  Batch: TStringList;
begin
  if FPendingDropPaths.Count = 0 then Exit;
  Batch := TStringList.Create;
  try
    Batch.Assign(FPendingDropPaths);
    FPendingDropPaths.Clear;
    StartImportPaths(Batch);
  finally
    Batch.Free;
  end;
end;

procedure TMainForm.FormDropFiles(Sender: TObject;
  const FileNames: array of string);
var
  I: Integer;
begin
  for I := 0 to High(FileNames) do
    FPendingDropPaths.Add(FileNames[I]);
  Application.QueueAsyncCall(@DoDeferredImport, 0);
end;

procedure TMainForm.FormKeyDown(Sender: TObject; var Key: Word;
  Shift: TShiftState);
begin
  if (Key = VK_SPACE) and not (ActiveControl is TEdit) then
  begin
    Key := 0;
    OnPlayPauseClick(nil);
  end;
end;

procedure TMainForm.OnSearchEditChange(Sender: TObject);
begin
  if FUpdatingSearchText then Exit;
  FSearchDebounce.Enabled := False;
  FSearchDebounce.Enabled := True;
end;

procedure TMainForm.OnClearGlobalClick(Sender: TObject);
var
  F: TSearchFilter;
begin
  FUpdatingSearchText := True;
  try
    FEdGlobalSearch.ReadOnly := False;
    FEdGlobalSearch.Font.Color := CLR_TEXT_PRIMARY;
    FBtnClearGlobal.Font.Color := CLR_TEXT_MUTED;
    FEdGlobalSearch.Text := '';
    FSimilarDisplayActive := False;
  finally
    FUpdatingSearchText := False;
  end;

  F := FFilterBar.Filter;
  if F.SearchMode = smSimilarAudio then
  begin
    F.SearchMode := smSemanticText; // Vector search default
    F.SimilarToSampleId := 0;
    FFilterBar.Filter := F;
  end;
  RefreshBrowser;
end;

procedure TMainForm.OnSearchDebounceTimer(Sender: TObject);
begin
  FSearchDebounce.Enabled := False;
  RefreshBrowser;
end;

procedure TMainForm.OnFilterBarChanged(Sender: TObject);
begin
  if FSimilarDisplayActive and (FFilterBar.Filter.SearchMode <> smSimilarAudio) then
  begin
    FUpdatingSearchText := True;
    try
      FEdGlobalSearch.ReadOnly := False;
      FEdGlobalSearch.Font.Color := CLR_TEXT_PRIMARY;
      FBtnClearGlobal.Font.Color := CLR_TEXT_MUTED;
      FEdGlobalSearch.Text := '';
      FSimilarDisplayActive := False;
    finally
      FUpdatingSearchText := False;
    end;
  end;
  RefreshBrowser;
end;

procedure TMainForm.OnTabAllClick(Sender: TObject);
begin
  FViewMode := bvmAllSamples;
  FBtnTabAll.Color := CLR_ROW_SELECTED;
  FBtnTabLibrary.Color := CLR_CARD_BG;
  RefreshBrowser;
end;

procedure TMainForm.OnTabLibraryClick(Sender: TObject);
begin
  FViewMode := bvmLibraryFolders;
  FBtnTabLibrary.Color := CLR_ROW_SELECTED;
  FBtnTabAll.Color := CLR_CARD_BG;
  RefreshBrowser;
end;

procedure TMainForm.OnAddSamplesClick(Sender: TObject);
var
  Pt: TPoint;
begin
  Pt := FBtnAddSamples.ClientToScreen(Classes.Point(0, FBtnAddSamples.Height));
  FAddMenu.PopUp(Pt.X, Pt.Y);
end;

procedure TMainForm.OnAddFolderMenuClick(Sender: TObject);
var
  Dlg: TSelectDirectoryDialog;
  SL: TStringList;
begin
  Dlg := TSelectDirectoryDialog.Create(Self);
  try
    if Dlg.Execute then
    begin
      SL := TStringList.Create;
      try
        SL.Add(Dlg.FileName);
        StartImportPaths(SL);
      finally
        SL.Free;
      end;
    end;
  finally
    Dlg.Free;
  end;
end;

procedure TMainForm.OnAddFilesMenuClick(Sender: TObject);
var
  Dlg: TOpenDialog;
begin
  Dlg := TOpenDialog.Create(Self);
  try
    Dlg.Options := Dlg.Options + [ofAllowMultiSelect];
    Dlg.Filter := 'Audio Files|*.wav;*.mp3;*.flac;*.ogg;*.aiff;*.aif|All Files|*.*';
    if Dlg.Execute then
      StartImportPaths(Dlg.Files);
  finally
    Dlg.Free;
  end;
end;

procedure TMainForm.OnTagAllClick(Sender: TObject);
var
  Node: PVirtualNode;
  Data: PTreeNodeData;
  Ids: array of Int64;
  Cnt, Cap, TaggedCount: Integer;
  TagInput: string;
begin
  Cnt := 0;
  Cap := 128;
  SetLength(Ids, Cap);
  Node := FTree.GetFirst;
  while Node <> nil do
  begin
    Data := FTree.GetNodeData(Node);
    if Data^.Kind = nkSample then
    begin
      if Cnt >= Cap then
      begin
        Cap := Cap * 2;
        SetLength(Ids, Cap);
      end;
      Ids[Cnt] := Data^.Sample.Id;
      Inc(Cnt);
    end;
    Node := FTree.GetNext(Node);
  end;
  SetLength(Ids, Cnt);

  if Cnt = 0 then
  begin
    ShowMessage('No samples in the current view to tag.');
    Exit;
  end;

  TagInput := '';
  if not InputQuery('Tag All Results',
    Format('Enter tag(s) (comma-separated) to add to %d displayed sample(s):', [Cnt]),
    TagInput) then
    Exit;

  TagInput := Trim(TagInput);
  if TagInput = '' then Exit;

  TaggedCount := FRepo.AddTagToSamples(Ids, TagInput);
  FLblImportStatus.Caption := Format('Added tag "%s" to %d sample(s).', [TagInput, TaggedCount]);
  if FHasCurrentSample then
  begin
    FCurrentSample := FRepo.GetSampleById(FCurrentSample.Id, False);
    FEdInspTags.Text := FCurrentSample.Tags;
  end;
  RefreshBrowser;
end;

procedure TMainForm.OnFindSimilarClick(Sender: TObject);
var
  F: TSearchFilter;
begin
  if not FHasCurrentSample then
  begin
    ShowMessage('Select a sample first to find acoustically similar sounds.');
    Exit;
  end;
  F := FFilterBar.Filter;
  F.SearchMode := smSimilarAudio;
  F.SimilarToSampleId := FCurrentSample.Id;
  FFilterBar.Filter := F;

  FUpdatingSearchText := True;
  try
    FSimilarDisplayActive := True;
    FEdGlobalSearch.ReadOnly := True;
    FEdGlobalSearch.Font.Color := CLR_ACCENT_CYAN;
    FBtnClearGlobal.Font.Color := CLR_ACCENT_CYAN;
    FEdGlobalSearch.Text := 'Find Similar: ' + FCurrentSample.FileName;
  finally
    FUpdatingSearchText := False;
  end;

  RefreshBrowser;
end;

procedure TMainForm.OnToggleInspectorClick(Sender: TObject);
begin
  FConfig.ShowRightInspector := not FConfig.ShowRightInspector;
  FPnlInspector.Visible := FConfig.ShowRightInspector;
  FSplitterRight.Visible := FConfig.ShowRightInspector;
end;

procedure TMainForm.OnCatalogRulesClick(Sender: TObject);
var
  Dlg: TCatalogRulesDialog;
begin
  Dlg := TCatalogRulesDialog.CreateDialog(Self, FRepo);
  try
    Dlg.ShowModal;
    RefreshFacetsAndCount;
    RefreshBrowser;
  finally
    Dlg.Free;
  end;
end;

procedure TMainForm.OnResyncAllClick(Sender: TObject);
var
  Roots: TFolderArray;
  Targets: TImportTargetArray;
  I: Integer;
begin
  if FImportWorker <> nil then
  begin
    FLblImportStatus.Caption := 'An import or resync is already running in the background...';
    Exit;
  end;
  Roots := FRepo.GetRootFolders;
  if Length(Roots) = 0 then
  begin
    FLblImportStatus.Caption := 'No folders in library to resync.';
    Exit;
  end;
  SetLength(Targets, Length(Roots));
  for I := 0 to High(Roots) do
  begin
    Targets[I].DiskPath := Roots[I].FullPath;
    Targets[I].ParentFolderId := 0;
    Targets[I].RootName := Roots[I].RootName;
    Targets[I].StopRootPath := Roots[I].FullPath;
    Targets[I].VirtualParent := '';
    Targets[I].PruneMissing := True;
  end;
  StartImportTargets(Targets, True);
end;

procedure TMainForm.OnResyncFolderMenuClick(Sender: TObject);
var
  Targets: TImportTargetArray;
  SlashPos: Integer;
  VParent, StopRoot: string;
begin
  if (not FHasContextNode) or (FContextKind <> nkFolder) then Exit;

  VParent := '';
  if FContextFolder.ParentId > 0 then
  begin
    SlashPos := LastDelimiter('/', FContextFolder.VirtualPath);
    if SlashPos > 1 then
      VParent := Copy(FContextFolder.VirtualPath, 1, SlashPos - 1);
  end;

  StopRoot := FRepo.GetRootPathForFolder(FContextFolder.Id);
  if StopRoot = '' then StopRoot := FContextFolder.FullPath;

  SetLength(Targets, 1);
  Targets[0].DiskPath := FContextFolder.FullPath;
  Targets[0].ParentFolderId := FContextFolder.ParentId;
  Targets[0].RootName := FContextFolder.RootName;
  Targets[0].StopRootPath := StopRoot;
  Targets[0].VirtualParent := VParent;
  Targets[0].PruneMissing := True;

  StartImportTargets(Targets, True);
end;

procedure TMainForm.ClearCurrentPreview;
begin
  RetireActivePreviewThread;
  FPreviewTitleStatus := '';
  UpdateWindowTitle;
  FAudio.Stop;
  FHasCurrentSample := False;
  FillChar(FCurrentSample, SizeOf(FCurrentSample), 0);
  FWaveform.ClearWaveform;
  LoadCoverImage('');
  FLblInspName.Caption := 'No sample selected';
  FLblInspSpecs.Caption := '';
  FEdInspGenre.Text := '';
  FEdInspInst.Text := '';
  FEdInspKey.Text := '';
  FEdInspBpm.Text := '';
  FCbInspType.ItemIndex := 0;
  FEdInspTags.Text := '';
  FLblInspCatalogs.Caption := 'Catalogs: -';
  FLblDeckBpm.Caption := 'BPM: --   KEY: --';
  UpdateTransportButtons;
end;

procedure TMainForm.OnShowInExplorerMenuClick(Sender: TObject);
var
  TargetPath, ParentDir: string;
begin
  if not FHasContextNode then Exit;

  if FContextKind = nkSample then
  begin
    TargetPath := FContextSample.FullPath;
    ParentDir := ExtractFileDir(TargetPath);
  end
  else
  begin
    TargetPath := ExcludeTrailingPathDelimiter(FContextFolder.FullPath);
    ParentDir := ExtractFileDir(TargetPath);
    if ParentDir = '' then
      ParentDir := TargetPath;
  end;

  {$IFDEF WINDOWS}
  if FileExists(TargetPath) or DirectoryExists(TargetPath) then
    ShellExecuteW(0, 'open', 'explorer.exe',
      PWideChar(UnicodeString('/select,"' + TargetPath + '"')), nil, SW_SHOWNORMAL)
  else if DirectoryExists(ParentDir) then
    OpenDocument(ParentDir)
  else
    ShowMessage('Folder not found on disk: ' + ParentDir);
  {$ELSE}
  if DirectoryExists(ParentDir) then
    OpenDocument(ParentDir)
  else if DirectoryExists(TargetPath) then
    OpenDocument(TargetPath)
  else
    ShowMessage('Folder not found on disk: ' + ParentDir);
  {$ENDIF}
end;

procedure TMainForm.OnCopyPathMenuClick(Sender: TObject);
var
  TargetPath: string;
begin
  if not FHasContextNode then Exit;
  if FContextKind = nkSample then
    TargetPath := FContextSample.FullPath
  else
    TargetPath := FContextFolder.FullPath;
  Clipboard.AsText := TargetPath;
  FLblImportStatus.Caption := 'Copied path: ' + TargetPath;
end;

procedure TMainForm.OnRemoveFromLibraryMenuClick(Sender: TObject);
var
  RemovedCnt: Integer;
  Prefix: string;
begin
  if not FHasContextNode then Exit;
  if FImportWorker <> nil then
  begin
    FLblImportStatus.Caption := 'Please wait for the active import/resync to finish before removing items.';
    Exit;
  end;

  if FContextKind = nkSample then
  begin
    FRepo.RemoveSampleFromLibrary(FContextSample.Id);
    if FHasCurrentSample and (FCurrentSample.Id = FContextSample.Id) then
      ClearCurrentPreview;
    FLblImportStatus.Caption := Format('Removed "%s" from library (disk file kept).',
      [FContextSample.FileName]);
  end
  else
  begin
    RemovedCnt := FRepo.RemoveFolderFromLibrary(FContextFolder.Id, FContextFolder.VirtualPath);
    Prefix := FContextFolder.VirtualPath + '/';
    if FHasCurrentSample and
       ((FCurrentSample.FolderId = FContextFolder.Id) or
        (Copy(FCurrentSample.VirtualPath, 1, Length(Prefix)) = Prefix)) then
      ClearCurrentPreview;
    FLblImportStatus.Caption := Format('Removed folder "%s" (%d samples) from library (disk files kept).',
      [FContextFolder.FolderName, RemovedCnt]);
  end;

  RefreshFacetsAndCount;
  RefreshBrowser;
end;

procedure TMainForm.OnSettingsClick(Sender: TObject);
var
  Dlg: TSettingsDialog;
begin
  Dlg := TSettingsDialog.CreateDialog(Self, FConfig, FDb, FRepo, FAudio);
  try
    if Dlg.ShowModal = mrOK then
    begin
      if not SameText(FDb.DbPath, FConfig.ResolveDatabasePath) then
        InitDatabase;
      if Dlg.AudioEngineChanged then
        InitAudioEngine;
      if Dlg.ThemeChanged then
        ApplyCurrentTheme;
    end;
    if Dlg.LibraryCleared then
    begin
      RefreshFacetsAndCount;
      RefreshBrowser;
      ClearCurrentPreview;
    end;
  finally
    Dlg.Free;
  end;
end;

procedure TMainForm.OnInspSaveClick(Sender: TObject);
var
  ST: TSampleType;
begin
  if not FHasCurrentSample then Exit;
  case FCbInspType.ItemIndex of
    1: ST := stLoop;
    2: ST := stOneShot;
  else
    ST := stUnknown;
  end;
  FRepo.UpdateSampleMetadata(FCurrentSample.Id, FEdInspGenre.Text,
    FEdInspInst.Text, FEdInspKey.Text, StrToFloatDef(FEdInspBpm.Text, 0),
    ST, FEdInspTags.Text);
  RefreshFacetsAndCount;
  RefreshBrowser;
end;

procedure TMainForm.OnPlayPauseClick(Sender: TObject);
begin
  if not FHasCurrentSample then Exit;
  if FAudio.IsPlaying then
    FAudio.Pause
  else
    FAudio.Play;
  UpdateTransportButtons;
end;

procedure TMainForm.OnStopClick(Sender: TObject);
begin
  FAudio.Stop;
  FWaveform.SetPositionMs(0);
  UpdateTransportButtons;
end;

procedure TMainForm.OnLoopClick(Sender: TObject);
begin
  FConfig.LoopPreview := not FConfig.LoopPreview;
  FAudio.SetLooping(FConfig.LoopPreview);
  if FConfig.LoopPreview then
    FBtnLoop.Color := CLR_ROW_SELECTED
  else
    FBtnLoop.Color := CLR_CARD_BG;
end;

procedure TMainForm.OnAutoPlayClick(Sender: TObject);
begin
  FConfig.AutoPlayOnSelect := not FConfig.AutoPlayOnSelect;
  if FConfig.AutoPlayOnSelect then
    FBtnAutoPlay.Color := CLR_ROW_SELECTED
  else
    FBtnAutoPlay.Color := CLR_CARD_BG;
end;

procedure TMainForm.OnRateClick(Sender: TObject);
var
  Rate: Single;
begin
  if not (Sender is TPanel) then Exit;
  Rate := TPanel(Sender).Tag / 100.0;
  FAudio.SetPlaybackRate(Rate);
  FBtnRateHalf.Color := CLR_CARD_BG;
  FBtnRateNormal.Color := CLR_CARD_BG;
  FBtnRateDouble.Color := CLR_CARD_BG;
  TPanel(Sender).Color := CLR_ROW_SELECTED;
end;

procedure TMainForm.OnVolumeChange(Sender: TObject);
begin
  FConfig.Volume := FTrackVolume.Position / 100.0;
  FAudio.SetVolume(FConfig.Volume);
end;

procedure TMainForm.OnZoomOutClick(Sender: TObject);
begin
  FWaveform.ZoomOut;
end;

procedure TMainForm.OnZoomInClick(Sender: TObject);
begin
  FWaveform.ZoomIn;
end;

procedure TMainForm.OnZoomFitClick(Sender: TObject);
begin
  FWaveform.ZoomFit;
end;

procedure TMainForm.OnWaveformSeek(Sender: TObject; PositionMs: Integer);
begin
  FAudio.SetPositionMs(PositionMs);
end;

procedure TMainForm.OnPlayTimerTick(Sender: TObject);
begin
  PollSearchWorker;
  PollPreviewLoader;
  FAudio.Tick;
  if FAudio.IsPlaying then
    FWaveform.SetPositionMs(FAudio.GetPositionMs);
  UpdateTransportButtons;
end;

procedure TMainForm.TreeGetNodeDataSize(Sender: TBaseVirtualTree;
  var NodeDataSize: Integer);
begin
  NodeDataSize := SizeOf(TTreeNodeData);
end;

procedure TMainForm.TreeFreeNode(Sender: TBaseVirtualTree; Node: PVirtualNode);
var
  Data: PTreeNodeData;
begin
  Data := Sender.GetNodeData(Node);
  Finalize(Data^);
end;

procedure TMainForm.TreeGetText(Sender: TBaseVirtualTree; Node: PVirtualNode;
  Column: TColumnIndex; TextType: TVSTTextType; var CellText: string);
var
  Data: PTreeNodeData;
begin
  Data := Sender.GetNodeData(Node);
  if Data^.Kind = nkFolder then
  begin
    case Column of
      0: CellText := '[DIR] ' + Data^.Folder.FolderName;
      1: CellText := Data^.Folder.VirtualPath;
      2: CellText := Data^.Folder.RootName;
    else
      CellText := '';
    end;
  end
  else
  begin
    case Column of
      0: CellText := Data^.Sample.FileName;
      1: CellText := Data^.Sample.VirtualPath;
      2: CellText := Data^.Sample.CatalogNames;
      3: CellText := SampleTypeToDisplay(Data^.Sample.SampleType);
      4: CellText := Data^.Sample.Genre;
      5: CellText := Data^.Sample.Instrument;
      6: CellText := Data^.Sample.MusicalKey;
      7: if Data^.Sample.BPM > 0 then CellText := Format('%.0f', [Data^.Sample.BPM]) else CellText := '';
      8: CellText := FormatDurationMs(Data^.Sample.DurationMs);
      9: CellText := Data^.Sample.Tags;
    else
      CellText := '';
    end;
  end;
end;

procedure TMainForm.TreeBeforeCellPaint(Sender: TBaseVirtualTree;
  TargetCanvas: TCanvas; Node: PVirtualNode; Column: TColumnIndex;
  CellPaintMode: TVTCellPaintMode; CellRect: TRect; var ContentRect: TRect);
var
  Data: PTreeNodeData;
begin
  if Sender.Selected[Node] then
    TargetCanvas.Brush.Color := CLR_ROW_SELECTED
  else
  begin
    Data := Sender.GetNodeData(Node);
    if (Data^.Kind = nkFolder) or ((Node^.Index and 1) = 1) then
      TargetCanvas.Brush.Color := CLR_ROW_ALT_BG
    else
      TargetCanvas.Brush.Color := CLR_BROWSER_BG;
  end;
  TargetCanvas.FillRect(CellRect);
end;

procedure TMainForm.TreePaintText(Sender: TBaseVirtualTree;
  const TargetCanvas: TCanvas; Node: PVirtualNode; Column: TColumnIndex;
  TextType: TVSTTextType);
var
  Data: PTreeNodeData;
begin
  Data := Sender.GetNodeData(Node);
  if Data^.Kind = nkFolder then
  begin
    if Data^.OfflineState = osUnknown then
    begin
      if DirectoryExists(Data^.Folder.FullPath) then
        Data^.OfflineState := osOnline
      else
        Data^.OfflineState := osOffline;
    end;
    if Data^.OfflineState = osOffline then
    begin
      TargetCanvas.Font.Color := CLR_TEXT_OFFLINE;
      TargetCanvas.Font.Style := [fsItalic];
    end
    else
    begin
      TargetCanvas.Font.Color := CLR_ACCENT_CYAN;
      if Column = 0 then
        TargetCanvas.Font.Style := [fsBold];
    end;
  end
  else
  begin
    if Data^.OfflineState = osUnknown then
    begin
      if FileExists(Data^.Sample.FullPath) then
        Data^.OfflineState := osOnline
      else
        Data^.OfflineState := osOffline;
    end;

    if Data^.OfflineState = osOffline then
    begin
      TargetCanvas.Font.Color := CLR_TEXT_OFFLINE;
      TargetCanvas.Font.Style := [fsItalic];
    end
    else if Column = 1 then
      TargetCanvas.Font.Color := CLR_TEXT_MUTED
    else
      TargetCanvas.Font.Color := CLR_TEXT_PRIMARY;
  end;
end;

procedure TMainForm.TreeChange(Sender: TBaseVirtualTree; Node: PVirtualNode);
var
  Data: PTreeNodeData;
begin
  if Node = nil then Exit;
  Data := Sender.GetNodeData(Node);
  if Data^.Kind = nkSample then
    SelectAndLoadSample(Data^.Sample, FConfig.AutoPlayOnSelect)
  else if Data^.Kind = nkFolder then
    LoadCoverImage(Data^.Folder.CoverPath);
end;

procedure TMainForm.TreeDblClick(Sender: TObject);
var
  Node: PVirtualNode;
  Data: PTreeNodeData;
begin
  Node := FTree.FocusedNode;
  if Node = nil then Exit;
  Data := FTree.GetNodeData(Node);
  if Data^.Kind = nkFolder then
    FTree.Expanded[Node] := not FTree.Expanded[Node]
  else
    SelectAndLoadSample(Data^.Sample, True);
end;

procedure TMainForm.TreeContextPopup(Sender: TObject; MousePos: TPoint;
  var Handled: Boolean);
var
  HitInfo: THitInfo;
  Node: PVirtualNode;
  Data: PTreeNodeData;
  ScreenPt: TPoint;
begin
  FHasContextNode := False;
  if (MousePos.X >= 0) and (MousePos.Y >= 0) then
  begin
    FTree.GetHitTestInfoAt(MousePos.X, MousePos.Y, True, HitInfo);
    Node := HitInfo.HitNode;
  end
  else
    Node := FTree.FocusedNode;

  if Node = nil then Exit;
  FTree.ClearSelection;
  FTree.Selected[Node] := True;
  FTree.FocusedNode := Node;

  Data := FTree.GetNodeData(Node);
  FContextKind := Data^.Kind;
  FHasContextNode := True;
  if Data^.Kind = nkFolder then
  begin
    FContextFolder := Data^.Folder;
    FMenuResyncFolder.Visible := True;
    FMenuResyncSep.Visible := True;
  end
  else
  begin
    FContextSample := Data^.Sample;
    FMenuResyncFolder.Visible := False;
    FMenuResyncSep.Visible := False;
  end;

  if (MousePos.X >= 0) and (MousePos.Y >= 0) then
    ScreenPt := FTree.ClientToScreen(MousePos)
  else
    ScreenPt := Mouse.CursorPos;

  FTreeContextMenu.PopUp(ScreenPt.X, ScreenPt.Y);
  Handled := True;
end;

procedure TMainForm.TreeHeaderClick(Sender: TVTHeader; HitInfo: TVTHeaderHitInfo);
begin
  if HitInfo.Button <> mbLeft then Exit;
  if HitInfo.Column = NoColumn then Exit;

  if FTree.Header.SortColumn <> HitInfo.Column then
  begin
    FTree.Header.SortColumn := HitInfo.Column;
    FTree.Header.SortDirection := sdAscending;
    FTree.SortTree(HitInfo.Column, sdAscending);
  end
  else if FTree.Header.SortDirection = sdAscending then
  begin
    FTree.Header.SortDirection := sdDescending;
    FTree.SortTree(HitInfo.Column, sdDescending);
  end
  else
  begin
    // Third click: return to No Sort
    FTree.Header.SortColumn := NoColumn;
    RefreshBrowser;
  end;
end;

procedure TMainForm.TreeCompareNodes(Sender: TBaseVirtualTree;
  Node1, Node2: PVirtualNode; Column: TColumnIndex; var Result: Integer);
var
  D1, D2: PTreeNodeData;
begin
  D1 := Sender.GetNodeData(Node1);
  D2 := Sender.GetNodeData(Node2);

  // Keep folders grouped above samples
  if D1^.Kind <> D2^.Kind then
  begin
    if D1^.Kind = nkFolder then Result := -1 else Result := 1;
    Exit;
  end;

  if D1^.Kind = nkFolder then
  begin
    case Column of
      1: Result := CompareText(D1^.Folder.VirtualPath, D2^.Folder.VirtualPath);
      2: Result := CompareText(D1^.Folder.RootName, D2^.Folder.RootName);
    else
      Result := CompareText(D1^.Folder.FolderName, D2^.Folder.FolderName);
    end;
    Exit;
  end;

  case Column of
    0: Result := CompareText(D1^.Sample.FileName, D2^.Sample.FileName);
    1: Result := CompareText(D1^.Sample.VirtualPath, D2^.Sample.VirtualPath);
    2: Result := CompareText(D1^.Sample.CatalogNames, D2^.Sample.CatalogNames);
    3: Result := CompareText(SampleTypeToDisplay(D1^.Sample.SampleType),
                             SampleTypeToDisplay(D2^.Sample.SampleType));
    4: Result := CompareText(D1^.Sample.Genre, D2^.Sample.Genre);
    5: Result := CompareText(D1^.Sample.Instrument, D2^.Sample.Instrument);
    6: Result := CompareText(D1^.Sample.MusicalKey, D2^.Sample.MusicalKey);
    7:
      if D1^.Sample.BPM < D2^.Sample.BPM then Result := -1
      else if D1^.Sample.BPM > D2^.Sample.BPM then Result := 1
      else Result := 0;
    8:
      if D1^.Sample.DurationMs < D2^.Sample.DurationMs then Result := -1
      else if D1^.Sample.DurationMs > D2^.Sample.DurationMs then Result := 1
      else Result := 0;
    9: Result := CompareText(D1^.Sample.Tags, D2^.Sample.Tags);
  else
    Result := CompareText(D1^.Sample.FileName, D2^.Sample.FileName);
  end;
end;

end.
