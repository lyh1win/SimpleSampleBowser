unit uTheme;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Graphics, LCLType, uTypes
  {$IFDEF WINDOWS}, Windows, Registry{$ENDIF};

var
  // Active theme colors (TColor = $00BBGGRR in LCL)
  CLR_HEADER_BG:     TColor = $003B342E;
  CLR_FILTER_BG:     TColor = $00342D28;
  CLR_TOOLBAR_BG:    TColor = $002D2723;
  CLR_BROWSER_BG:    TColor = $00241F1C;
  CLR_ROW_ALT_BG:    TColor = $0028221F;
  CLR_ROW_HOVER:     TColor = $0038302B;
  CLR_ROW_SELECTED:  TColor = $00503B2A;
  CLR_WAVEFORM_BG:   TColor = $001C1816;
  CLR_DECK_BG:       TColor = $002E2925;
  CLR_CARD_BG:       TColor = $00332C27;
  CLR_BORDER:        TColor = $00453D36;

  CLR_ACCENT_CYAN:   TColor = $00F2C56E;
  CLR_ACCENT_BLUE:   TColor = $00D9964A;
  CLR_WAVE_PLAYED:   TColor = $00F2C56E;
  CLR_WAVE_UNPLAYED: TColor = $008C7B6B;
  CLR_WAVE_CENTER:   TColor = $003D352E;

  CLR_TEXT_PRIMARY:  TColor = $00EEE8E4;
  CLR_TEXT_MUTED:    TColor = $00A0948A;
  CLR_TEXT_OFFLINE:  TColor = $006E655E;
  CLR_TEXT_BRIGHT:   TColor = $00FFFFFF;

function DetectSystemDarkMode: Boolean;
function IsCurrentThemeDark: Boolean;
procedure ApplyTheme(Mode: TAppThemeMode);
procedure EnableWinDarkTitleBar(Wnd: HWND; Dark: Boolean = True);

implementation

var
  GCurrentIsDark: Boolean = True;

function DetectSystemDarkMode: Boolean;
{$IFDEF WINDOWS}
var
  Reg: TRegistry;
begin
  Result := True;
  Reg := TRegistry.Create(KEY_READ);
  try
    Reg.RootKey := HKEY_CURRENT_USER;
    if Reg.OpenKeyReadOnly('Software\Microsoft\Windows\CurrentVersion\Themes\Personalize') then
    begin
      if Reg.ValueExists('AppsUseLightTheme') then
        Result := Reg.ReadInteger('AppsUseLightTheme') = 0;
      Reg.CloseKey;
    end;
  except
    Result := True;
  end;
  Reg.Free;
end;
{$ELSE}
var
  GtkTheme: string;
  RGB: LongInt;
  R, G, B, Luma: Integer;
begin
  GtkTheme := LowerCase(GetEnvironmentVariable('GTK_THEME'));
  if Pos('dark', GtkTheme) > 0 then
  begin
    Result := True;
    Exit;
  end;
  RGB := ColorToRGB(clWindow);
  R := RGB and $FF;
  G := (RGB shr 8) and $FF;
  B := (RGB shr 16) and $FF;
  Luma := (R * 299 + G * 587 + B * 114) div 1000;
  Result := Luma < 128;
end;
{$ENDIF}

function IsCurrentThemeDark: Boolean;
begin
  Result := GCurrentIsDark;
end;

procedure ApplyTheme(Mode: TAppThemeMode);
var
  UseDark: Boolean;
begin
  case Mode of
    tmLight: UseDark := False;
    tmSystem: UseDark := DetectSystemDarkMode;
  else
    UseDark := True;
  end;

  GCurrentIsDark := UseDark;
  if UseDark then
  begin
    CLR_HEADER_BG     := $003B342E; // #2E343B
    CLR_FILTER_BG     := $00342D28; // #282D34
    CLR_TOOLBAR_BG    := $002D2723; // #23272D
    CLR_BROWSER_BG    := $00241F1C; // #1C1F24
    CLR_ROW_ALT_BG    := $0028221F; // #1F2228
    CLR_ROW_HOVER     := $0038302B; // #2B3038
    CLR_ROW_SELECTED  := $00503B2A; // #2A3B50
    CLR_WAVEFORM_BG   := $001C1816; // #16181C
    CLR_DECK_BG       := $002E2925; // #25292E
    CLR_CARD_BG       := $00332C27; // #272C33
    CLR_BORDER        := $00453D36; // #363D45

    CLR_ACCENT_CYAN   := $00F2C56E; // #6EC5F2
    CLR_ACCENT_BLUE   := $00D9964A; // #4A96D9
    CLR_WAVE_PLAYED   := $00F2C56E; // #6EC5F2
    CLR_WAVE_UNPLAYED := $008C7B6B; // #6B7B8C
    CLR_WAVE_CENTER   := $003D352E; // #2E353D

    CLR_TEXT_PRIMARY  := $00EEE8E4; // #E4E8EE
    CLR_TEXT_MUTED    := $00A0948A; // #8A94A0
    CLR_TEXT_OFFLINE  := $006E655E; // #5E656E
    CLR_TEXT_BRIGHT   := $00FFFFFF; // #FFFFFF
  end
  else
  begin
    // Clean modern studio light palette
    CLR_HEADER_BG     := $00ECE6E0; // #E0E6EC
    CLR_FILTER_BG     := $00F3EFEA; // #EAEFF3
    CLR_TOOLBAR_BG    := $00F7F4F1; // #F1F4F7
    CLR_BROWSER_BG    := $00FFFFFF; // #FFFFFF
    CLR_ROW_ALT_BG    := $00FAF7F4; // #F4F7FA
    CLR_ROW_HOVER     := $00EEE6DE; // #DEE6EE
    CLR_ROW_SELECTED  := $00F5DEC4; // #C4DEF5
    CLR_WAVEFORM_BG   := $00F5F0EB; // #EBF0F5
    CLR_DECK_BG       := $00EFEBE6; // #E6EBEF
    CLR_CARD_BG       := $00E6DFD8; // #D8DFE6
    CLR_BORDER        := $00D4CCC4; // #C4CCD4

    CLR_ACCENT_CYAN   := $00D17619; // #1976D1 (crisp blue on light)
    CLR_ACCENT_BLUE   := $00E5881E; // #1E88E5
    CLR_WAVE_PLAYED   := $00D17619; // #1976D1
    CLR_WAVE_UNPLAYED := $00B5A598; // #98A5B5
    CLR_WAVE_CENTER   := $00DDD5CD; // #CDD5DD

    CLR_TEXT_PRIMARY  := $002B241E; // #1E242B
    CLR_TEXT_MUTED    := $007D7064; // #64707D
    CLR_TEXT_OFFLINE  := $00B8B0A8; // #A8B0B8
    CLR_TEXT_BRIGHT   := $0014100C; // #0C1014
  end;
end;

{$IFDEF WINDOWS}
type
  TDwmSetWindowAttribute = function(hwnd: HWND; dwAttribute: DWORD;
    pvAttribute: Pointer; cbAttribute: DWORD): HRESULT; stdcall;

procedure EnableWinDarkTitleBar(Wnd: HWND; Dark: Boolean);
const
  DWMWA_USE_IMMERSIVE_DARK_MODE_BEFORE_20H1 = 19;
  DWMWA_USE_IMMERSIVE_DARK_MODE = 20;
var
  DwmLib: HMODULE;
  SetAttr: TDwmSetWindowAttribute;
  DarkVal: BOOL;
begin
  if Wnd = 0 then Exit;
  DwmLib := LoadLibraryW('dwmapi.dll');
  if DwmLib = 0 then Exit;
  try
    Pointer(SetAttr) := GetProcAddress(DwmLib, 'DwmSetWindowAttribute');
    if Assigned(SetAttr) then
    begin
      DarkVal := Dark;
      if Failed(SetAttr(Wnd, DWMWA_USE_IMMERSIVE_DARK_MODE, @DarkVal, SizeOf(DarkVal))) then
        SetAttr(Wnd, DWMWA_USE_IMMERSIVE_DARK_MODE_BEFORE_20H1, @DarkVal, SizeOf(DarkVal));
    end;
  finally
    FreeLibrary(DwmLib);
  end;
end;
{$ELSE}
procedure EnableWinDarkTitleBar(Wnd: HWND; Dark: Boolean);
begin
  // Title bars on Linux follow the desktop/GTK/Qt theme.
end;
{$ENDIF}

end.
