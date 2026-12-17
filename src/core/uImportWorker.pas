unit uImportWorker;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, SyncObjs, md5, uTypes, uSqliteDatabase, uSampleRepository,
  uMetadataParser, uVectorEmbedder, uWavReader;

type
  TImportTaskItem = record
    FilePath: string;
    RootName: string;
    StopRootPath: string;
    FolderId: Int64;
    VirtualFolderPath: string;
    FolderCoverPath: string;
    FolderCoverResolved: Boolean;
    PruneCheckOnly: Boolean;
  end;

  TImportWorker = class(TThread)
  private
    FTargets: TImportTargetArray;
    FDb: TSqliteDatabase;
    FRepo: TSampleRepository;
    FAutoCatalogFromRoot: Boolean;
    FRules: TCatalogRuleArray;
    FProgressLock: TCriticalSection;
    FProgress: TImportProgress;
    FTasks: array of TImportTaskItem;
    FTaskCount: Integer;
    FTaskCap: Integer;
    FIsResync: Boolean;

    procedure SetProgress(const AStatus, AFile, APath: string;
      ATotalFiles, AScanned, AImported, ASkipped, ARemoved: Integer);
    procedure AddTask(const Item: TImportTaskItem);
    procedure CollectDirectory(const DirPath, RootName, StopRootPath: string;
      ParentFolderId: Int64; const VirtualParent: string;
      SeenSamples, SeenFolders: TStringList;
      RootCoverKnown: Boolean = False; const InheritedCover: string = '');
    function ProcessTask(const Task: TImportTaskItem; SkipUnchanged: Boolean): Boolean;
  protected
    procedure Execute; override;
  public
    constructor Create(ADb: TSqliteDatabase; const DroppedPaths: TStrings;
      AAutoCatalogFromRoot: Boolean); overload;
    constructor CreateTargets(ADb: TSqliteDatabase; const ATargets: TImportTargetArray;
      AAutoCatalogFromRoot: Boolean; AIsResync: Boolean = True);
    destructor Destroy; override;

    function GetProgressSnapshot: TImportProgress;
  end;

implementation

const
  COMMIT_BATCH_SIZE = 100;

constructor TImportWorker.Create(ADb: TSqliteDatabase;
  const DroppedPaths: TStrings; AAutoCatalogFromRoot: Boolean);
var
  I: Integer;
  Targets: TImportTargetArray;
begin
  SetLength(Targets, DroppedPaths.Count);
  for I := 0 to DroppedPaths.Count - 1 do
  begin
    Targets[I].DiskPath := DroppedPaths[I];
    Targets[I].ParentFolderId := 0;
    Targets[I].RootName := '';
    Targets[I].StopRootPath := '';
    Targets[I].VirtualParent := '';
    Targets[I].PruneMissing := False;
  end;
  CreateTargets(ADb, Targets, AAutoCatalogFromRoot, False);
end;

constructor TImportWorker.CreateTargets(ADb: TSqliteDatabase;
  const ATargets: TImportTargetArray; AAutoCatalogFromRoot: Boolean;
  AIsResync: Boolean);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FDb := ADb;
  FRepo := TSampleRepository.Create(FDb);
  FTargets := Copy(ATargets);
  FAutoCatalogFromRoot := AAutoCatalogFromRoot;
  FIsResync := AIsResync;
  FProgressLock := TCriticalSection.Create;
  FillChar(FProgress, SizeOf(FProgress), 0);
  if FIsResync then
    FProgress.StatusText := 'Resyncing folders...'
  else
    FProgress.StatusText := 'Preparing import...';
  FTaskCount := 0;
  FTaskCap := 0;
end;

destructor TImportWorker.Destroy;
begin
  FProgressLock.Free;
  FRepo.Free;
  inherited Destroy;
end;

function TImportWorker.GetProgressSnapshot: TImportProgress;
begin
  FProgressLock.Enter;
  try
    Result := FProgress;
  finally
    FProgressLock.Leave;
  end;
end;

procedure TImportWorker.SetProgress(const AStatus, AFile, APath: string;
  ATotalFiles, AScanned, AImported, ASkipped, ARemoved: Integer);
begin
  FProgressLock.Enter;
  try
    FProgress.StatusText := AStatus;
    FProgress.CurrentFile := AFile;
    FProgress.CurrentPath := APath;
    FProgress.TotalFiles := ATotalFiles;
    FProgress.TotalScanned := AScanned;
    FProgress.ImportedCount := AImported;
    FProgress.SkippedCount := ASkipped;
    FProgress.RemovedCount := ARemoved;
  finally
    FProgressLock.Leave;
  end;
end;

procedure TImportWorker.AddTask(const Item: TImportTaskItem);
begin
  if FTaskCount >= FTaskCap then
  begin
    if FTaskCap = 0 then
      FTaskCap := 256
    else
      FTaskCap := FTaskCap * 2;
    SetLength(FTasks, FTaskCap);
  end;
  FTasks[FTaskCount] := Item;
  Inc(FTaskCount);
end;

procedure TImportWorker.CollectDirectory(const DirPath, RootName,
  StopRootPath: string; ParentFolderId: Int64; const VirtualParent: string;
  SeenSamples, SeenFolders: TStringList;
  RootCoverKnown: Boolean; const InheritedCover: string);
var
  CleanDir, FolderName, VirtualPath, CoverPath, FilePath, Ext: string;
  FolderId: Int64;
  SR: TSearchRec;
  SubDirs, Files: TStringList;
  I: Integer;
  Item: TImportTaskItem;
begin
  if Terminated then Exit;
  CleanDir := ExcludeTrailingPathDelimiter(ExpandFileName(DirPath));
  FolderName := ExtractFileName(CleanDir);
  if FolderName = '' then FolderName := CleanDir;

  if VirtualParent = '' then
    VirtualPath := '/ROOT/' + FolderName
  else
    VirtualPath := VirtualParent + '/' + FolderName;

  if RootCoverKnown then
    CoverPath := InheritedCover
  else
    CoverPath := FindCoverImageForFolder(CleanDir, StopRootPath);
  FolderId := FRepo.UpsertFolder(ParentFolderId, RootName, FolderName,
    CleanDir, VirtualPath, CoverPath);

  if SeenFolders <> nil then
    SeenFolders.Add(CleanDir);

  SetProgress('Scanning folders...', FolderName, CleanDir, FTaskCount, FTaskCount, 0, 0, 0);

  SubDirs := TStringList.Create;
  Files := TStringList.Create;
  try
    if FindFirst(IncludeTrailingPathDelimiter(CleanDir) + '*', faAnyFile, SR) = 0 then
    begin
      repeat
        if (SR.Name = '.') or (SR.Name = '..') then Continue;
        if (SR.Attr and faDirectory) <> 0 then
          SubDirs.Add(IncludeTrailingPathDelimiter(CleanDir) + SR.Name)
        else
          Files.Add(IncludeTrailingPathDelimiter(CleanDir) + SR.Name);
      until FindNext(SR) <> 0;
      FindClose(SR);
    end;

    SubDirs.Sort;
    Files.Sort;

    for I := 0 to Files.Count - 1 do
    begin
      if Terminated then Exit;
      FilePath := ExpandFileName(Files[I]);
      Ext := LowerCase(ExtractFileExt(FilePath));
      if IsSupportedAudioExt(Ext) then
      begin
        if SeenSamples <> nil then
          SeenSamples.Add(FilePath);
        Item.FilePath := FilePath;
        Item.RootName := RootName;
        Item.StopRootPath := StopRootPath;
        Item.FolderId := FolderId;
        Item.VirtualFolderPath := VirtualPath;
        Item.FolderCoverPath := CoverPath;
        Item.FolderCoverResolved := True;
        Item.PruneCheckOnly := False;
        AddTask(Item);
      end;
    end;

    for I := 0 to SubDirs.Count - 1 do
    begin
      if Terminated then Exit;
      CollectDirectory(SubDirs[I], RootName, StopRootPath, FolderId, VirtualPath,
        SeenSamples, SeenFolders, True, CoverPath);
    end;
  finally
    SubDirs.Free;
    Files.Free;
  end;
end;

function TImportWorker.ProcessTask(const Task: TImportTaskItem;
  SkipUnchanged: Boolean): Boolean;
var
  Sample: TSampleItem;
  WavInfo: TWavInfo;
  Meta: TParsedSampleMetadata;
  Ext, ResolvedCover: string;
  SR: TSearchRec;
  CurSize, CurMTime, ExistingId, OldSize, OldMTime: Int64;
  OldCover: string;
begin
  Result := False;
  Ext := LowerCase(ExtractFileExt(Task.FilePath));
  FillChar(Sample, SizeOf(Sample), 0);
  FillChar(WavInfo, SizeOf(WavInfo), 0);

  Sample.FolderId := Task.FolderId;
  Sample.FileName := ExtractFileName(Task.FilePath);
  Sample.FullPath := ExpandFileName(Task.FilePath);
  Sample.VirtualPath := Task.VirtualFolderPath + '/' + Sample.FileName;
  Sample.FileExt := Copy(Ext, 2, Length(Ext));

  CurSize := 0;
  CurMTime := 0;
  if FindFirst(Sample.FullPath, faAnyFile, SR) = 0 then
  begin
    CurSize := SR.Size;
    CurMTime := SR.Time;
    FindClose(SR);
  end;
  Sample.FileSize := CurSize;
  Sample.FileMTime := CurMTime;

  if Task.FolderCoverResolved or (Task.FolderCoverPath <> '') then
    ResolvedCover := Task.FolderCoverPath
  else
    ResolvedCover := FindCoverImageForFolder(ExtractFileDir(Sample.FullPath), Task.StopRootPath);
  Sample.CoverPath := ResolvedCover;

  // On resync, skip expensive audio decoding if file size & mtime are unchanged
  if SkipUnchanged and
     FRepo.GetSampleQuickMeta(Sample.FullPath, ExistingId, OldSize, OldMTime, OldCover) and
     (OldSize = CurSize) and (OldMTime = CurMTime) then
  begin
    if OldCover <> ResolvedCover then
      FRepo.UpdateSampleCoverPath(ExistingId, ResolvedCover);
    Result := False; // skipped re-decode
    Exit;
  end;

  try
    Sample.FileHash := MD5Print(MD5File(Sample.FullPath));
  except
    Sample.FileHash := '';
  end;

  if Ext = '.wav' then
  begin
    WavInfo := ReadWavInfoAndPeaks(Sample.FullPath, True);
    if WavInfo.Valid then
    begin
      Sample.DurationMs := WavInfo.DurationMs;
      Sample.SampleRate := WavInfo.SampleRate;
      Sample.Channels := WavInfo.Channels;
      Sample.BitDepth := WavInfo.BitsPerSample;
      Sample.WaveformPeaks := WavInfo.WaveformPeaks;
      Sample.AudioEmbedding := BuildAudioEmbeddingFromMono(WavInfo.MonoSamples, WavInfo.SampleRate);
    end;
  end;

  Meta := ParseSampleMetadata(Sample.FullPath, Sample.FileName,
    (Ext = '.wav') and WavInfo.HasSmplLoop, Sample.DurationMs);
  Sample.Genre := Meta.Genre;
  Sample.Instrument := Meta.Instrument;
  Sample.MusicalKey := Meta.MusicalKey;
  Sample.BPM := Meta.BPM;
  Sample.SampleType := Meta.SampleType;

  FRepo.UpsertSample(Sample, FRules, FAutoCatalogFromRoot, Task.RootName);
  Result := True;
end;

procedure TImportWorker.Execute;
var
  TIdx, I, TargetCount, Imported, Skipped, Removed, TotalDone: Integer;
  TargetImported, TargetSkipped: Integer;
  P, CleanPath, ParentDir, RootName, StopRoot, CoverPath, Ext, VRoot: string;
  FolderId: Int64;
  Item: TImportTaskItem;
  InTx: Boolean;
  SeenSamples, SeenFolders: TStringList;
begin
  InTx := False;
  Imported := 0;
  Skipped := 0;
  Removed := 0;
  TotalDone := 0;
  TargetCount := Length(FTargets);
  try
    FRules := FRepo.ListCatalogRules;

    // Process one dropped/resync target at a time so large multi-folder imports
    // start committing samples right away without holding one giant DB transaction.
    for TIdx := 0 to TargetCount - 1 do
    begin
      if Terminated then Break;
      P := Trim(FTargets[TIdx].DiskPath);
      if P = '' then Continue;
      CleanPath := ExcludeTrailingPathDelimiter(ExpandFileName(P));

      FTaskCount := 0;

      // Phase 1 (for this target): Scan folders & prune missing items
      FDb.Lock;
      try
        FDb.BeginTransaction;
        InTx := True;
      finally
        FDb.Unlock;
      end;

      try
        if DirectoryExists(CleanPath) then
        begin
          RootName := FTargets[TIdx].RootName;
          if RootName = '' then RootName := ExtractFileName(CleanPath);
          if RootName = '' then RootName := 'Samples';

          StopRoot := FTargets[TIdx].StopRootPath;
          if StopRoot = '' then StopRoot := CleanPath;

          if FTargets[TIdx].PruneMissing then
          begin
            SeenSamples := TStringList.Create;
            SeenSamples.CaseSensitive := False;
            SeenSamples.Sorted := True;
            SeenSamples.Duplicates := dupIgnore;
            SeenFolders := TStringList.Create;
            SeenFolders.CaseSensitive := False;
            SeenFolders.Sorted := True;
            SeenFolders.Duplicates := dupIgnore;
          end
          else
          begin
            SeenSamples := nil;
            SeenFolders := nil;
          end;

          try
            CollectDirectory(CleanPath, RootName, StopRoot,
              FTargets[TIdx].ParentFolderId, FTargets[TIdx].VirtualParent,
              SeenSamples, SeenFolders);

            if (not Terminated) and FTargets[TIdx].PruneMissing then
            begin
              if FTargets[TIdx].VirtualParent = '' then
                VRoot := '/ROOT/' + ExtractFileName(CleanPath)
              else
                VRoot := FTargets[TIdx].VirtualParent + '/' + ExtractFileName(CleanPath);
              Removed := Removed + FRepo.PruneMissingUnderFolder(VRoot, SeenSamples, SeenFolders);
            end;
          finally
            SeenSamples.Free;
            SeenFolders.Free;
          end;
        end
        else if FTargets[TIdx].PruneMissing then
        begin
          // Entire folder was deleted from disk
          if FTargets[TIdx].VirtualParent = '' then
            VRoot := '/ROOT/' + ExtractFileName(CleanPath)
          else
            VRoot := FTargets[TIdx].VirtualParent + '/' + ExtractFileName(CleanPath);
          Removed := Removed + FRepo.PruneMissingUnderFolder(VRoot, nil, nil);
        end
        else if FileExists(CleanPath) then
        begin
          Ext := LowerCase(ExtractFileExt(CleanPath));
          if IsSupportedAudioExt(Ext) then
          begin
            ParentDir := ExcludeTrailingPathDelimiter(ExtractFileDir(CleanPath));
            RootName := ExtractFileName(ParentDir);
            if RootName = '' then RootName := 'Loose Samples';
            CoverPath := FindCoverImageForFolder(ParentDir, ParentDir);
            FolderId := FRepo.UpsertFolder(0, RootName, RootName, ParentDir,
              '/ROOT/' + RootName, CoverPath);
            Item.FilePath := CleanPath;
            Item.RootName := RootName;
            Item.StopRootPath := ParentDir;
            Item.FolderId := FolderId;
            Item.VirtualFolderPath := '/ROOT/' + RootName;
            Item.FolderCoverPath := CoverPath;
            Item.FolderCoverResolved := True;
            Item.PruneCheckOnly := False;
            AddTask(Item);
          end;
        end;

        FDb.Lock;
        try
          FDb.Commit;
          InTx := False;
        finally
          FDb.Unlock;
        end;
      except
        on E: Exception do
        begin
          if InTx then
          begin
            FDb.Lock;
            try
              FDb.Rollback;
              InTx := False;
            finally
              FDb.Unlock;
            end;
          end;
          raise;
        end;
      end;

      // Phase 2 (for this target): Process audio samples in batched WAL transactions
      if (not Terminated) and (FTaskCount > 0) then
      begin
        TargetImported := 0;
        TargetSkipped := 0;

        FDb.Lock;
        try
          FDb.BeginTransaction;
          InTx := True;
        finally
          FDb.Unlock;
        end;

        try
          for I := 0 to FTaskCount - 1 do
          begin
            if Terminated then Break;

            SetProgress(
              'Importing samples...',
              ExtractFileName(FTasks[I].FilePath),
              FTasks[I].VirtualFolderPath,
              FTaskCount, I + 1, TargetImported, TargetSkipped, Removed);

            try
              if ProcessTask(FTasks[I], FIsResync) then
              begin
                Inc(Imported);
                Inc(TargetImported);
              end
              else
              begin
                Inc(Skipped);
                Inc(TargetSkipped);
              end;
            except
              Inc(Skipped);
              Inc(TargetSkipped);
            end;
            Inc(TotalDone);

            // Commit & notify UI after every folder finishes (or every COMMIT_BATCH_SIZE files)
            if (I = FTaskCount - 1) or
               (FTasks[I + 1].FolderId <> FTasks[I].FolderId) or
               ((TotalDone mod COMMIT_BATCH_SIZE) = 0) then
            begin
              FDb.Lock;
              try
                FDb.Commit;
                if I < FTaskCount - 1 then
                  FDb.BeginTransaction
                else
                  InTx := False;
              finally
                FDb.Unlock;
              end;

              if (I = FTaskCount - 1) or (FTasks[I + 1].FolderId <> FTasks[I].FolderId) then
              begin
                FProgressLock.Enter;
                try
                  Inc(FProgress.CompletedFolderGen);
                finally
                  FProgressLock.Leave;
                end;
              end;
            end;
          end;

          if InTx then
          begin
            FDb.Lock;
            try
              FDb.Commit;
              InTx := False;
            finally
              FDb.Unlock;
            end;
          end;
        except
          on E: Exception do
          begin
            if InTx then
            begin
              FDb.Lock;
              try
                FDb.Rollback;
                InTx := False;
              finally
                FDb.Unlock;
              end;
            end;
            raise;
          end;
        end;
      end;
    end;

    FProgressLock.Enter;
    try
      FProgress.TotalFiles := TotalDone;
      FProgress.ImportedCount := Imported;
      FProgress.SkippedCount := Skipped;
      FProgress.RemovedCount := Removed;
      FProgress.Cancelled := Terminated;
      if Terminated then
        FProgress.StatusText := Format('Import cancelled (%d imported).', [Imported])
      else if FIsResync then
        FProgress.StatusText := Format('Resync complete: %d added/updated, %d unchanged, %d removed.',
          [Imported, Skipped, Removed])
      else
        FProgress.StatusText := Format('Imported %d samples.', [Imported]);
    finally
      FProgressLock.Leave;
    end;
  except
    on E: Exception do
    begin
      FProgressLock.Enter;
      try
        FProgress.ErrorMessage := E.Message;
        FProgress.StatusText := 'Import error: ' + E.Message;
      finally
        FProgressLock.Leave;
      end;
    end;
  end;

  FProgressLock.Enter;
  try
    FProgress.Finished := True;
  finally
    FProgressLock.Leave;
  end;
end;

end.
