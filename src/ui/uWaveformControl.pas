unit uWaveformControl;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Controls, Graphics, Math, uTypes, uTheme;

type
  TWaveformSeekEvent = procedure(Sender: TObject; PositionMs: Integer) of object;

  TWaveformControl = class(TCustomControl)
  private
    FPeaks: TWaveformPeaks;
    FDurationMs: Integer;
    FPositionMs: Integer;
    FZoom: Single;
    FViewOffset: Single; // 0.0..1.0 normalized start of visible window
    FDragging: Boolean;
    FBackBuffer: TBitmap;
    FOnSeek: TWaveformSeekEvent;
    procedure UpdatePositionFromMouse(X: Integer);
  protected
    procedure Paint; override;
    procedure Resize; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;

    procedure SetWaveform(const APeaks: TWaveformPeaks; ADurationMs: Integer);
    procedure ClearWaveform;
    procedure SetPositionMs(APosMs: Integer);
    procedure ZoomIn;
    procedure ZoomOut;
    procedure ZoomFit;
    procedure ApplyCurrentTheme;

    property DurationMs: Integer read FDurationMs;
    property PositionMs: Integer read FPositionMs;
    property Zoom: Single read FZoom;
    property OnSeek: TWaveformSeekEvent read FOnSeek write FOnSeek;
  end;

implementation

constructor TWaveformControl.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  ControlStyle := ControlStyle + [csOpaque];
  FZoom := 1.0;
  FViewOffset := 0.0;
  FDurationMs := 0;
  FPositionMs := 0;
  FDragging := False;
  FBackBuffer := TBitmap.Create;
  Color := CLR_WAVEFORM_BG;
  Cursor := crHandPoint;
end;

destructor TWaveformControl.Destroy;
begin
  FBackBuffer.Free;
  inherited Destroy;
end;

procedure TWaveformControl.Resize;
begin
  inherited Resize;
  if (Width > 0) and (Height > 0) then
    FBackBuffer.SetSize(Width, Height);
  Invalidate;
end;

procedure TWaveformControl.SetWaveform(const APeaks: TWaveformPeaks;
  ADurationMs: Integer);
begin
  FPeaks := Copy(APeaks);
  FDurationMs := ADurationMs;
  FPositionMs := 0;
  FZoom := 1.0;
  FViewOffset := 0.0;
  Invalidate;
end;

procedure TWaveformControl.ClearWaveform;
begin
  SetLength(FPeaks, 0);
  FDurationMs := 0;
  FPositionMs := 0;
  Invalidate;
end;

procedure TWaveformControl.SetPositionMs(APosMs: Integer);
begin
  if APosMs <> FPositionMs then
  begin
    FPositionMs := EnsureRange(APosMs, 0, Max(0, FDurationMs));
    Invalidate;
  end;
end;

procedure TWaveformControl.ZoomIn;
begin
  FZoom := Min(16.0, FZoom * 1.5);
  FViewOffset := EnsureRange(FViewOffset, 0.0, Max(0.0, 1.0 - (1.0 / FZoom)));
  Invalidate;
end;

procedure TWaveformControl.ZoomOut;
begin
  FZoom := Max(1.0, FZoom / 1.5);
  if FZoom <= 1.01 then
  begin
    FZoom := 1.0;
    FViewOffset := 0.0;
  end
  else
    FViewOffset := EnsureRange(FViewOffset, 0.0, Max(0.0, 1.0 - (1.0 / FZoom)));
  Invalidate;
end;

procedure TWaveformControl.ZoomFit;
begin
  FZoom := 1.0;
  FViewOffset := 0.0;
  Invalidate;
end;

procedure TWaveformControl.ApplyCurrentTheme;
begin
  Color := CLR_WAVEFORM_BG;
  Invalidate;
end;

procedure TWaveformControl.UpdatePositionFromMouse(X: Integer);
var
  NormX, WinSpan, TargetNorm: Single;
  NewPosMs: Integer;
begin
  if (Width <= 0) or (FDurationMs <= 0) then Exit;
  NormX := EnsureRange(X / Width, 0.0, 1.0);
  WinSpan := 1.0 / Max(1.0, FZoom);
  TargetNorm := EnsureRange(FViewOffset + NormX * WinSpan, 0.0, 1.0);
  NewPosMs := Round(TargetNorm * FDurationMs);
  FPositionMs := NewPosMs;
  Invalidate;
  if Assigned(FOnSeek) then
    FOnSeek(Self, NewPosMs);
end;

procedure TWaveformControl.MouseDown(Button: TMouseButton; Shift: TShiftState;
  X, Y: Integer);
begin
  inherited MouseDown(Button, Shift, X, Y);
  if Button = mbLeft then
  begin
    FDragging := True;
    UpdatePositionFromMouse(X);
  end;
end;

procedure TWaveformControl.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseMove(Shift, X, Y);
  if FDragging then
    UpdatePositionFromMouse(X);
end;

procedure TWaveformControl.MouseUp(Button: TMouseButton; Shift: TShiftState;
  X, Y: Integer);
begin
  inherited MouseUp(Button, Shift, X, Y);
  if Button = mbLeft then
    FDragging := False;
end;

procedure TWaveformControl.Paint;
var
  C: TCanvas;
  W, H, MidY, X, PeakCount, PeakIdx: Integer;
  WinSpan, NormX, PlayNorm, MinV, MaxV: Single;
  YTop, YBot: Integer;
  PlayX: Integer;
  TimeText: string;
begin
  W := Width;
  H := Height;
  if (W <= 0) or (H <= 0) then Exit;

  if (FBackBuffer.Width <> W) or (FBackBuffer.Height <> H) then
    FBackBuffer.SetSize(W, H);

  C := FBackBuffer.Canvas;
  C.Brush.Color := CLR_WAVEFORM_BG;
  C.FillRect(0, 0, W, H);

  // Subtle border & center line
  C.Pen.Color := CLR_BORDER;
  C.Rectangle(0, 0, W, H);
  MidY := H div 2;
  C.Pen.Color := CLR_WAVE_CENTER;
  C.MoveTo(1, MidY);
  C.LineTo(W - 1, MidY);

  PeakCount := Length(FPeaks);
  if (PeakCount = 0) or (FDurationMs <= 0) then
  begin
    C.Font.Color := CLR_TEXT_MUTED;
    C.Font.Size := 9;
    TimeText := 'Select a sample to preview waveform';
    C.TextOut((W - C.TextWidth(TimeText)) div 2, MidY - (C.TextHeight(TimeText) div 2), TimeText);
    Canvas.Draw(0, 0, FBackBuffer);
    Exit;
  end;

  WinSpan := 1.0 / Max(1.0, FZoom);
  PlayNorm := FPositionMs / FDurationMs;

  for X := 1 to W - 2 do
  begin
    NormX := FViewOffset + (X / W) * WinSpan;
    if (NormX < 0.0) or (NormX > 1.0) then Continue;
    PeakIdx := EnsureRange(Trunc(NormX * PeakCount), 0, PeakCount - 1);

    MinV := FPeaks[PeakIdx].MinVal / 128.0;
    MaxV := FPeaks[PeakIdx].MaxVal / 128.0;

    YTop := MidY - Round(MaxV * (MidY - 6));
    YBot := MidY - Round(MinV * (MidY - 6));
    if YBot <= YTop then YBot := YTop + 1;

    if NormX <= PlayNorm then
      C.Pen.Color := CLR_WAVE_PLAYED
    else
      C.Pen.Color := CLR_WAVE_UNPLAYED;

    C.MoveTo(X, YTop);
    C.LineTo(X, YBot);
  end;

  // Playhead cursor
  if (PlayNorm >= FViewOffset) and (PlayNorm <= FViewOffset + WinSpan) then
  begin
    PlayX := Round(((PlayNorm - FViewOffset) / WinSpan) * W);
    C.Pen.Color := CLR_TEXT_BRIGHT;
    C.MoveTo(PlayX, 2);
    C.LineTo(PlayX, H - 2);
  end;

  // Timecode overlay top-right
  C.Font.Color := CLR_TEXT_MUTED;
  C.Font.Size := 8;
  TimeText := FormatDurationMs(FPositionMs) + ' / ' + FormatDurationMs(FDurationMs);
  C.Brush.Style := bsClear;
  C.TextOut(W - C.TextWidth(TimeText) - 8, 4, TimeText);

  Canvas.Draw(0, 0, FBackBuffer);
end;

end.
