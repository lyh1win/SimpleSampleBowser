unit uSplashForm;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, ExtCtrls, StdCtrls,
  uConfig, uTheme;

type
  TStartupStatusProc = procedure(const StatusText: string) of object;

  TSplashForm = class(TForm)
  private
    FPnlFrame: TPanel;
    FPnlAccentTop: TPanel;
    FLblTitle: TLabel;
    FLblSubtitle: TLabel;
    FLblStatus: TLabel;
  public
    constructor CreateSplash;
    procedure SetStatus(const AStatus: string);
  end;

implementation

constructor TSplashForm.CreateSplash;
var
  Cfg: TAppConfig;
begin
  inherited CreateNew(nil);

  Cfg := TAppConfig.Create;
  try
    Cfg.Load;
    ApplyTheme(Cfg.ThemeMode);
  finally
    Cfg.Free;
  end;

  BorderStyle := bsNone;
  FormStyle := fsStayOnTop;
  Position := poScreenCenter;
  Width := 420;
  Height := 176;
  Color := CLR_BORDER;
  Font.Name := 'Segoe UI';
  Font.Size := 9;
  Font.Color := CLR_TEXT_PRIMARY;

  FPnlFrame := TPanel.Create(Self);
  FPnlFrame.Parent := Self;
  FPnlFrame.Align := alClient;
  FPnlFrame.BorderSpacing.Around := 1;
  FPnlFrame.BevelOuter := bvNone;
  FPnlFrame.Color := CLR_HEADER_BG;

  FPnlAccentTop := TPanel.Create(Self);
  FPnlAccentTop.Parent := FPnlFrame;
  FPnlAccentTop.Align := alTop;
  FPnlAccentTop.Height := 4;
  FPnlAccentTop.BevelOuter := bvNone;
  FPnlAccentTop.Color := CLR_ACCENT_CYAN;

  FLblTitle := TLabel.Create(Self);
  FLblTitle.Parent := FPnlFrame;
  FLblTitle.Left := 26;
  FLblTitle.Top := 30;
  FLblTitle.Caption := 'Simple Sample Browser';
  FLblTitle.Font.Size := 20;
  FLblTitle.Font.Style := [fsBold];
  FLblTitle.Font.Color := CLR_TEXT_BRIGHT;

  FLblSubtitle := TLabel.Create(Self);
  FLblSubtitle.Parent := FPnlFrame;
  FLblSubtitle.Left := 28;
  FLblSubtitle.Top := 72;
  FLblSubtitle.Caption := 'Sound Sample Library (Embedded SQLite)';
  FLblSubtitle.Font.Size := 10;
  FLblSubtitle.Font.Color := CLR_ACCENT_CYAN;

  FLblStatus := TLabel.Create(Self);
  FLblStatus.Parent := FPnlFrame;
  FLblStatus.Left := 28;
  FLblStatus.Top := 128;
  FLblStatus.Width := 364;
  FLblStatus.AutoSize := False;
  FLblStatus.Caption := 'Starting up...';
  FLblStatus.Font.Size := 9;
  FLblStatus.Font.Color := CLR_TEXT_MUTED;
end;

procedure TSplashForm.SetStatus(const AStatus: string);
begin
  FLblStatus.Caption := AStatus;
  FLblStatus.Update;
  Update;
  Application.ProcessMessages;
end;

end.
