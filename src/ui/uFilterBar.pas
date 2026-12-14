unit uFilterBar;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Controls, ExtCtrls, Menus, Graphics, Dialogs,
  uTypes, uTheme;

type
  TFilterChangedEvent = procedure(Sender: TObject) of object;

  TFilterBar = class(TPanel)
  private
    FFilter: TSearchFilter;
    FBtnInstrument: TPanel;
    FBtnGenre: TPanel;
    FBtnCatalog: TPanel;
    FBtnType: TPanel;
    FBtnKey: TPanel;
    FBtnFormat: TPanel;
    FBtnBpm: TPanel;
    FBtnDuplicates: TPanel;
    FBtnSearchMode: TPanel;
    FBtnClear: TPanel;

    FPopup: TPopupMenu;
    FActiveFacetKind: Integer;
    FOnFilterChanged: TFilterChangedEvent;

    FFacets: TFacetLists;

    function CreateFilterButton(const ACaption: string; ATag: PtrInt;
      AWidth: Integer): TPanel;
    procedure OnBtnClick(Sender: TObject);
    procedure OnBtnMouseEnter(Sender: TObject);
    procedure OnBtnMouseLeave(Sender: TObject);
    procedure OnPopupItemClick(Sender: TObject);
    procedure ShowFacetMenu(Btn: TPanel; Kind: Integer);
    procedure ShowBpmPrompt;
    procedure UpdateCaptions;
    procedure SetFilter(const AValue: TSearchFilter);
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;

    procedure UpdateFacets(const AFacets: TFacetLists);
    procedure ResetFilters(Notify: Boolean = True);
    procedure ApplyCurrentTheme;

    property Filter: TSearchFilter read FFilter write SetFilter;
    property OnFilterChanged: TFilterChangedEvent read FOnFilterChanged write FOnFilterChanged;
  end;

implementation

const
  FACET_INSTRUMENT = 1;
  FACET_GENRE      = 2;
  FACET_CATALOG    = 3;
  FACET_TYPE       = 4;
  FACET_KEY        = 5;
  FACET_FORMAT     = 6;
  FACET_BPM        = 7;
  FACET_DUPLICATES = 8;
  FACET_MODE       = 9;
  FACET_CLEAR      = 10;

constructor TFilterBar.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  BevelOuter := bvNone;
  Color := CLR_FILTER_BG;
  Height := 36;
  FFilter := DefaultSearchFilter;

  FFacets.Genres := TStringList.Create;
  FFacets.Instruments := TStringList.Create;
  FFacets.Keys := TStringList.Create;
  FFacets.Catalogs := TStringList.Create;
  FFacets.Formats := TStringList.Create;

  FPopup := TPopupMenu.Create(Self);

  FBtnInstrument := CreateFilterButton('INSTRUMENTS v', FACET_INSTRUMENT, 122);
  FBtnGenre := CreateFilterButton('GENRES v', FACET_GENRE, 102);
  FBtnCatalog := CreateFilterButton('CATALOGS v', FACET_CATALOG, 112);
  FBtnType := CreateFilterButton('LOOP / 1-SHOT v', FACET_TYPE, 124);
  FBtnFormat := CreateFilterButton('FORMATS v', FACET_FORMAT, 98);
  FBtnKey := CreateFilterButton('KEY v', FACET_KEY, 86);
  FBtnBpm := CreateFilterButton('BPM v', FACET_BPM, 88);
  FBtnDuplicates := CreateFilterButton('DUPLICATES', FACET_DUPLICATES, 96);
  FBtnSearchMode := CreateFilterButton('Search Mode: Vector', FACET_MODE, 158);
  FBtnClear := CreateFilterButton('CLEAR', FACET_CLEAR, 64);

  UpdateCaptions;
end;

destructor TFilterBar.Destroy;
begin
  FFacets.Genres.Free;
  FFacets.Instruments.Free;
  FFacets.Keys.Free;
  FFacets.Catalogs.Free;
  FFacets.Formats.Free;
  inherited Destroy;
end;

function TFilterBar.CreateFilterButton(const ACaption: string; ATag: PtrInt;
  AWidth: Integer): TPanel;
begin
  Result := TPanel.Create(Self);
  Result.Parent := Self;
  Result.Align := alLeft;
  Result.Width := AWidth;
  Result.BevelOuter := bvNone;
  Result.Color := CLR_FILTER_BG;
  Result.Font.Color := CLR_TEXT_PRIMARY;
  Result.Font.Size := 8;
  Result.Font.Style := [fsBold];
  Result.Caption := ACaption;
  Result.Tag := ATag;
  Result.Cursor := crHandPoint;
  Result.OnClick := @OnBtnClick;
  Result.OnMouseEnter := @OnBtnMouseEnter;
  Result.OnMouseLeave := @OnBtnMouseLeave;
end;

procedure TFilterBar.ApplyCurrentTheme;
var
  I: Integer;
  P: TPanel;
begin
  Color := CLR_FILTER_BG;
  for I := 0 to ControlCount - 1 do
  begin
    if Controls[I] is TPanel then
    begin
      P := TPanel(Controls[I]);
      P.Color := CLR_FILTER_BG;
      P.Font.Color := CLR_TEXT_PRIMARY;
    end;
  end;
  UpdateCaptions;
end;

procedure TFilterBar.OnBtnMouseEnter(Sender: TObject);
begin
  if Sender is TPanel then
    TPanel(Sender).Color := CLR_ROW_HOVER;
end;

procedure TFilterBar.OnBtnMouseLeave(Sender: TObject);
begin
  if Sender is TPanel then
  begin
    if (Sender = FBtnDuplicates) and FFilter.DuplicatesOnly then
      TPanel(Sender).Color := CLR_ROW_SELECTED
    else
      TPanel(Sender).Color := CLR_FILTER_BG;
  end;
end;

procedure TFilterBar.UpdateFacets(const AFacets: TFacetLists);
begin
  FFacets.Genres.Assign(AFacets.Genres);
  FFacets.Instruments.Assign(AFacets.Instruments);
  FFacets.Keys.Assign(AFacets.Keys);
  FFacets.Catalogs.Assign(AFacets.Catalogs);
  FFacets.Formats.Assign(AFacets.Formats);
end;

procedure TFilterBar.SetFilter(const AValue: TSearchFilter);
begin
  FFilter := AValue;
  UpdateCaptions;
end;

procedure TFilterBar.ResetFilters(Notify: Boolean);
begin
  FFilter.Genre := '';
  FFilter.Instrument := '';
  FFilter.CatalogName := '';
  FFilter.SampleType := '';
  FFilter.MusicalKey := '';
  FFilter.FileExt := '';
  FFilter.BpmMin := 0;
  FFilter.BpmMax := 0;
  FFilter.DuplicatesOnly := False;
  FFilter.SearchMode := smSemanticText; // Vector search default
  FFilter.SimilarToSampleId := 0;
  UpdateCaptions;
  if Notify and Assigned(FOnFilterChanged) then
    FOnFilterChanged(Self);
end;

procedure TFilterBar.UpdateCaptions;
  function Cap(const Base, Val: string): string;
  begin
    if Val = '' then Result := Base + ' v'
    else Result := Val + ' v';
  end;
begin
  FBtnInstrument.Caption := Cap('INSTRUMENTS', FFilter.Instrument);
  FBtnGenre.Caption := Cap('GENRES', FFilter.Genre);
  FBtnCatalog.Caption := Cap('CATALOGS', FFilter.CatalogName);
  if FFilter.SampleType = 'loop' then
    FBtnType.Caption := 'LOOP v'
  else if FFilter.SampleType = 'one_shot' then
    FBtnType.Caption := 'ONE-SHOT v'
  else
    FBtnType.Caption := 'LOOP / 1-SHOT v';
  FBtnFormat.Caption := Cap('FORMATS', UpperCase(FFilter.FileExt));
  FBtnKey.Caption := Cap('KEY', FFilter.MusicalKey);
  if (FFilter.BpmMin > 0) or (FFilter.BpmMax > 0) then
    FBtnBpm.Caption := Format('%.0f-%.0f', [FFilter.BpmMin, FFilter.BpmMax])
  else
    FBtnBpm.Caption := 'BPM v';

  if FFilter.DuplicatesOnly then
  begin
    FBtnDuplicates.Color := CLR_ROW_SELECTED;
    FBtnDuplicates.Font.Color := CLR_ACCENT_CYAN;
  end
  else
  begin
    FBtnDuplicates.Color := CLR_FILTER_BG;
    FBtnDuplicates.Font.Color := CLR_TEXT_PRIMARY;
  end;

  case FFilter.SearchMode of
    smKeyword:      FBtnSearchMode.Caption := 'Search Mode: Exact';
    smSemanticText: FBtnSearchMode.Caption := 'Search Mode: Vector';
    smSimilarAudio: FBtnSearchMode.Caption := 'Search Mode: Similar';
  end;
end;

procedure TFilterBar.OnPopupItemClick(Sender: TObject);
var
  Item: TMenuItem;
  Val: string;
begin
  if not (Sender is TMenuItem) then Exit;
  Item := TMenuItem(Sender);
  if Item.Tag = -1 then
    Val := ''
  else
    Val := Item.Caption;

  case FActiveFacetKind of
    FACET_INSTRUMENT: FFilter.Instrument := Val;
    FACET_GENRE:      FFilter.Genre := Val;
    FACET_CATALOG:    FFilter.CatalogName := Val;
    FACET_KEY:        FFilter.MusicalKey := Val;
    FACET_FORMAT:     FFilter.FileExt := LowerCase(Val);
    FACET_TYPE:
      begin
        if Item.Tag = 1 then FFilter.SampleType := 'loop'
        else if Item.Tag = 2 then FFilter.SampleType := 'one_shot'
        else FFilter.SampleType := '';
      end;
  end;
  UpdateCaptions;
  if Assigned(FOnFilterChanged) then
    FOnFilterChanged(Self);
end;

procedure TFilterBar.ShowFacetMenu(Btn: TPanel; Kind: Integer);
var
  SL: TStringList;
  I: Integer;
  MI: TMenuItem;
  Pt: TPoint;

  procedure AddItem(const ACap: string; ATag: PtrInt; Checked: Boolean);
  begin
    MI := TMenuItem.Create(FPopup);
    MI.Caption := ACap;
    MI.Tag := ATag;
    MI.Checked := Checked;
    MI.OnClick := @OnPopupItemClick;
    FPopup.Items.Add(MI);
  end;

begin
  FActiveFacetKind := Kind;
  FPopup.Items.Clear;
  AddItem('(All)', -1, False);

  if Kind = FACET_TYPE then
  begin
    AddItem('Loop', 1, FFilter.SampleType = 'loop');
    AddItem('One-Shot', 2, FFilter.SampleType = 'one_shot');
  end
  else
  begin
    SL := nil;
    case Kind of
      FACET_INSTRUMENT: SL := FFacets.Instruments;
      FACET_GENRE:      SL := FFacets.Genres;
      FACET_CATALOG:    SL := FFacets.Catalogs;
      FACET_KEY:        SL := FFacets.Keys;
      FACET_FORMAT:     SL := FFacets.Formats;
    end;
    if SL <> nil then
      for I := 0 to SL.Count - 1 do
        AddItem(SL[I], I, False);
  end;

  Pt := Btn.ClientToScreen(Point(0, Btn.Height));
  FPopup.PopUp(Pt.X, Pt.Y);
end;

procedure TFilterBar.ShowBpmPrompt;
var
  SMin, SMax: string;
begin
  SMin := FloatToStr(FFilter.BpmMin);
  SMax := FloatToStr(FFilter.BpmMax);
  if InputQuery('Filter by BPM Range', 'Minimum BPM (0 for none):', SMin) then
  begin
    if InputQuery('Filter by BPM Range', 'Maximum BPM (0 for none):', SMax) then
    begin
      FFilter.BpmMin := StrToFloatDef(SMin, 0);
      FFilter.BpmMax := StrToFloatDef(SMax, 0);
      UpdateCaptions;
      if Assigned(FOnFilterChanged) then
        FOnFilterChanged(Self);
    end;
  end;
end;

procedure TFilterBar.OnBtnClick(Sender: TObject);
var
  Btn: TPanel;
begin
  if not (Sender is TPanel) then Exit;
  Btn := TPanel(Sender);
  case Btn.Tag of
    FACET_INSTRUMENT, FACET_GENRE, FACET_CATALOG,
    FACET_TYPE, FACET_KEY, FACET_FORMAT:
      ShowFacetMenu(Btn, Btn.Tag);
    FACET_BPM:
      ShowBpmPrompt;
    FACET_DUPLICATES:
      begin
        FFilter.DuplicatesOnly := not FFilter.DuplicatesOnly;
        UpdateCaptions;
        if Assigned(FOnFilterChanged) then
          FOnFilterChanged(Self);
      end;
    FACET_MODE:
      begin
        if FFilter.SearchMode = smSemanticText then
          FFilter.SearchMode := smKeyword
        else
        begin
          FFilter.SearchMode := smSemanticText;
          FFilter.SimilarToSampleId := 0;
        end;
        UpdateCaptions;
        if Assigned(FOnFilterChanged) then
          FOnFilterChanged(Self);
      end;
    FACET_CLEAR:
      ResetFilters(True);
  end;
end;

end.
