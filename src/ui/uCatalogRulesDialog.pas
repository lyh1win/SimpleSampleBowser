unit uCatalogRulesDialog;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, StdCtrls, ExtCtrls, Dialogs,
  uTypes, uTheme, uSampleRepository;

type
  TCatalogRulesDialog = class(TForm)
  private
    FRepo: TSampleRepository;
    FRules: TCatalogRuleArray;
    FLstRules: TListBox;
    FEdCatalog: TEdit;
    FEdPattern: TEdit;
    FCbTarget: TComboBox;
    FChkRegex: TCheckBox;
    FEdPriority: TEdit;
    procedure RefreshRules;
    procedure OnAddRuleClick(Sender: TObject);
    procedure OnDeleteRuleClick(Sender: TObject);
    procedure OnRematchClick(Sender: TObject);
  public
    constructor CreateDialog(AOwner: TComponent; ARepo: TSampleRepository);
  end;

implementation

constructor TCatalogRulesDialog.CreateDialog(AOwner: TComponent; ARepo: TSampleRepository);
var
  Lbl: TLabel;
  BtnAdd, BtnDel, BtnRematch, BtnClose: TButton;
begin
  inherited CreateNew(AOwner);
  FRepo := ARepo;

  Caption := 'Catalog Auto-Tagging Rules';
  Width := 620;
  Height := 450;
  Position := poOwnerFormCenter;
  Color := CLR_BROWSER_BG;
  Font.Color := CLR_TEXT_PRIMARY;
  EnableWinDarkTitleBar(Handle, IsCurrentThemeDark);

  Lbl := TLabel.Create(Self);
  Lbl.Parent := Self;
  Lbl.Left := 16; Lbl.Top := 14;
  Lbl.Caption := 'Active Catalog Rules (samples matching Path/Filename are auto-added to Catalog):';

  FLstRules := TListBox.Create(Self);
  FLstRules.Parent := Self;
  FLstRules.Left := 16; FLstRules.Top := 36;
  FLstRules.Width := 588; FLstRules.Height := 196;
  FLstRules.Color := CLR_TOOLBAR_BG;
  FLstRules.Font.Color := CLR_TEXT_PRIMARY;

  Lbl := TLabel.Create(Self);
  Lbl.Parent := Self;
  Lbl.Left := 16; Lbl.Top := 248;
  Lbl.Caption := 'Catalog Name:';

  FEdCatalog := TEdit.Create(Self);
  FEdCatalog.Parent := Self;
  FEdCatalog.Left := 116; FEdCatalog.Top := 244; FEdCatalog.Width := 210;

  Lbl := TLabel.Create(Self);
  Lbl.Parent := Self;
  Lbl.Left := 342; Lbl.Top := 248;
  Lbl.Caption := 'Target:';

  FCbTarget := TComboBox.Create(Self);
  FCbTarget.Parent := Self;
  FCbTarget.Left := 394; FCbTarget.Top := 244; FCbTarget.Width := 110;
  FCbTarget.Style := csDropDownList;
  FCbTarget.Items.Add('both');
  FCbTarget.Items.Add('path');
  FCbTarget.Items.Add('filename');
  FCbTarget.ItemIndex := 0;

  Lbl := TLabel.Create(Self);
  Lbl.Parent := Self;
  Lbl.Left := 514; Lbl.Top := 248;
  Lbl.Caption := 'Pri:';

  FEdPriority := TEdit.Create(Self);
  FEdPriority.Parent := Self;
  FEdPriority.Left := 540; FEdPriority.Top := 244; FEdPriority.Width := 64;
  FEdPriority.Text := '100';

  Lbl := TLabel.Create(Self);
  Lbl.Parent := Self;
  Lbl.Left := 16; Lbl.Top := 284;
  Lbl.Caption := 'Match Pattern:';

  FEdPattern := TEdit.Create(Self);
  FEdPattern.Parent := Self;
  FEdPattern.Left := 116; FEdPattern.Top := 280; FEdPattern.Width := 360;

  FChkRegex := TCheckBox.Create(Self);
  FChkRegex.Parent := Self;
  FChkRegex.Left := 488; FChkRegex.Top := 282;
  FChkRegex.Caption := 'Regex';
  FChkRegex.Checked := False;

  BtnAdd := TButton.Create(Self);
  BtnAdd.Parent := Self;
  BtnAdd.Left := 16; BtnAdd.Top := 326; BtnAdd.Width := 110;
  BtnAdd.Caption := 'Add Rule';
  BtnAdd.OnClick := @OnAddRuleClick;

  BtnDel := TButton.Create(Self);
  BtnDel.Parent := Self;
  BtnDel.Left := 136; BtnDel.Top := 326; BtnDel.Width := 130;
  BtnDel.Caption := 'Delete Selected';
  BtnDel.OnClick := @OnDeleteRuleClick;

  BtnRematch := TButton.Create(Self);
  BtnRematch.Parent := Self;
  BtnRematch.Left := 276; BtnRematch.Top := 326; BtnRematch.Width := 170;
  BtnRematch.Caption := 'Rematch All Samples';
  BtnRematch.OnClick := @OnRematchClick;

  BtnClose := TButton.Create(Self);
  BtnClose.Parent := Self;
  BtnClose.Left := 514; BtnClose.Top := 390; BtnClose.Width := 90;
  BtnClose.Caption := 'Close';
  BtnClose.ModalResult := mrOk;
  BtnClose.Default := True;

  RefreshRules;
end;

procedure TCatalogRulesDialog.RefreshRules;
var
  I: Integer;
  ModeStr: string;
begin
  FLstRules.Items.Clear;
  FRules := FRepo.ListCatalogRules;
  for I := 0 to High(FRules) do
  begin
    if FRules[I].IsRegex then ModeStr := 'regex' else ModeStr := 'contains';
    FLstRules.Items.Add(Format('[#%d | pri=%d] %s  <=  %s:%s "%s"',
      [FRules[I].Id, FRules[I].Priority, FRules[I].CatalogName,
       FRules[I].MatchTarget, ModeStr, FRules[I].Pattern]));
  end;
end;

procedure TCatalogRulesDialog.OnAddRuleClick(Sender: TObject);
var
  CatName, Pat, TargetStr: string;
  Pri: Integer;
begin
  CatName := Trim(FEdCatalog.Text);
  Pat := Trim(FEdPattern.Text);
  if (CatName = '') or (Pat = '') then
  begin
    ShowMessage('Please enter both a Catalog Name and a Match Pattern.');
    Exit;
  end;

  TargetStr := FCbTarget.Text;
  if TargetStr = '' then TargetStr := 'both';
  Pri := StrToIntDef(Trim(FEdPriority.Text), 100);

  FRepo.AddCatalogRule(CatName, Pat, TargetStr, FChkRegex.Checked, Pri);
  FEdPattern.Text := '';
  RefreshRules;
end;

procedure TCatalogRulesDialog.OnDeleteRuleClick(Sender: TObject);
var
  Idx: Integer;
begin
  Idx := FLstRules.ItemIndex;
  if (Idx < 0) or (Idx > High(FRules)) then
  begin
    ShowMessage('Select a rule to delete.');
    Exit;
  end;
  FRepo.DeleteCatalogRule(FRules[Idx].Id);
  RefreshRules;
end;

procedure TCatalogRulesDialog.OnRematchClick(Sender: TObject);
begin
  Screen.Cursor := crHourGlass;
  try
    FRepo.RematchAllCatalogRules;
  finally
    Screen.Cursor := crDefault;
  end;
  ShowMessage('Re-applied all catalog rules across the library.');
end;

end.
