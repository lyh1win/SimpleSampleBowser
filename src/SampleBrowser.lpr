program SampleBrowser;

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Interfaces, // this includes the LCL widgetset
  Forms, {$IFDEF USE_LAZ_VT}laz.virtualtreeview_package{$ELSE}virtualtreeview_package{$ENDIF},
  uTypes, uConfig, uMetadataParser, uVectorEmbedder, uImportWorker, uPreviewLoader, uSearchWorker,
  uSqlite3Api, uSqliteDatabase, uVectorSearch, uSampleRepository,
  uWavReader, uAudioEngine,
  uTheme, uWaveformControl, uFilterBar, uSettingsDialog, uCatalogRulesDialog,
  uSplashForm, uMainForm;

var
  Splash: TSplashForm;

begin
  RequireDerivedFormResource := False;
  Application.Scaled := True;
  Application.Initialize;

  Splash := TSplashForm.CreateSplash;
  try
    Splash.Show;
    Splash.SetStatus('Initializing interface...');
    Application.CreateForm(TMainForm, MainForm);
    MainForm.LoadLibraryOnStartup(@Splash.SetStatus);
  finally
    Splash.Close;
    Splash.Free;
  end;

  Application.Run;
end.
