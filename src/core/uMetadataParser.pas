unit uMetadataParser;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, RegExpr, uTypes;

type
  TParsedSampleMetadata = record
    Genre: string;
    Instrument: string;
    MusicalKey: string;
    BPM: Single;
    SampleType: TSampleType;
  end;

function ParseSampleMetadata(const FullPath, FileName: string;
  HasSmplLoop: Boolean = False; DurationMs: Integer = 0): TParsedSampleMetadata;

function MatchesCatalogRule(const Rule: TCatalogRule;
  const FullPath, FileName: string): Boolean;

function IsCoverImageExt(const FileName: string): Boolean;
function FindCoverImageForFolder(const FolderPath, StopAtRootPath: string): string;
function FindCoverPngForFolder(const FolderPath, StopAtRootPath: string): string;
function IsSupportedAudioExt(const Ext: string): Boolean;

implementation

type
  TKeywordPair = record
    Token: string;
    Canonical: string;
  end;

const
  INSTRUMENT_MAP: array[0..38] of TKeywordPair = (
    (Token: 'kick'; Canonical: 'Kick'),
    (Token: 'kicks'; Canonical: 'Kick'),
    (Token: 'bd'; Canonical: 'Kick'),
    (Token: 'snare'; Canonical: 'Snare'),
    (Token: 'snares'; Canonical: 'Snare'),
    (Token: 'sd'; Canonical: 'Snare'),
    (Token: 'hihat'; Canonical: 'Hi-Hat'),
    (Token: 'hi-hat'; Canonical: 'Hi-Hat'),
    (Token: 'hat'; Canonical: 'Hi-Hat'),
    (Token: 'hats'; Canonical: 'Hi-Hat'),
    (Token: 'hh'; Canonical: 'Hi-Hat'),
    (Token: 'clap'; Canonical: 'Clap'),
    (Token: 'claps'; Canonical: 'Clap'),
    (Token: 'perc'; Canonical: 'Percussion'),
    (Token: 'percussion'; Canonical: 'Percussion'),
    (Token: 'drum'; Canonical: 'Drums'),
    (Token: 'drums'; Canonical: 'Drums'),
    (Token: '808'; Canonical: '808'),
    (Token: 'sub'; Canonical: 'Bass'),
    (Token: 'bass'; Canonical: 'Bass'),
    (Token: 'synth'; Canonical: 'Synth'),
    (Token: 'lead'; Canonical: 'Lead'),
    (Token: 'pad'; Canonical: 'Pad'),
    (Token: 'pads'; Canonical: 'Pad'),
    (Token: 'pluck'; Canonical: 'Pluck'),
    (Token: 'arp'; Canonical: 'Arp'),
    (Token: 'guitar'; Canonical: 'Guitar'),
    (Token: 'piano'; Canonical: 'Piano'),
    (Token: 'keys'; Canonical: 'Keys'),
    (Token: 'organ'; Canonical: 'Keys'),
    (Token: 'vocal'; Canonical: 'Vocal'),
    (Token: 'vocals'; Canonical: 'Vocal'),
    (Token: 'vox'; Canonical: 'Vocal'),
    (Token: 'fx'; Canonical: 'FX'),
    (Token: 'riser'; Canonical: 'FX'),
    (Token: 'impact'; Canonical: 'FX'),
    (Token: 'sweep'; Canonical: 'FX'),
    (Token: 'brass'; Canonical: 'Brass'),
    (Token: 'strings'; Canonical: 'Strings')
  );

  GENRE_MAP: array[0..25] of TKeywordPair = (
    (Token: 'chiptune'; Canonical: 'Chiptune'),
    (Token: '8bit'; Canonical: 'Chiptune'),
    (Token: '8-bit'; Canonical: 'Chiptune'),
    (Token: 'house'; Canonical: 'House'),
    (Token: 'techno'; Canonical: 'Techno'),
    (Token: 'edm'; Canonical: 'EDM'),
    (Token: 'trap'; Canonical: 'Trap'),
    (Token: 'hiphop'; Canonical: 'Hip-Hop'),
    (Token: 'hip-hop'; Canonical: 'Hip-Hop'),
    (Token: 'dnb'; Canonical: 'Drum & Bass'),
    (Token: 'dubstep'; Canonical: 'Dubstep'),
    (Token: 'rock'; Canonical: 'Rock'),
    (Token: 'lofi'; Canonical: 'Lo-Fi'),
    (Token: 'lo-fi'; Canonical: 'Lo-Fi'),
    (Token: 'ambient'; Canonical: 'Ambient'),
    (Token: 'cinematic'; Canonical: 'Cinematic'),
    (Token: 'funk'; Canonical: 'Funk'),
    (Token: 'jazz'; Canonical: 'Jazz'),
    (Token: 'orchestral'; Canonical: 'Orchestral'),
    (Token: 'pop'; Canonical: 'Pop'),
    (Token: 'trance'; Canonical: 'Trance'),
    (Token: 'synthwave'; Canonical: 'Synthwave'),
    (Token: 'retrowave'; Canonical: 'Synthwave'),
    (Token: 'acid'; Canonical: 'Acid'),
    (Token: 'acoustic'; Canonical: 'Acoustic'),
    (Token: 'electro'; Canonical: 'Electro')
  );

procedure TokenizeString(const S: string; Tokens: TStringList);
var
  I, StartPos: Integer;
  Ch, PrevCh: Char;
  IsBoundary: Boolean;
begin
  StartPos := 0;
  PrevCh := #0;
  for I := 1 to Length(S) + 1 do
  begin
    if I <= Length(S) then
      Ch := S[I]
    else
      Ch := ' ';

    if Ch in ['A'..'Z', 'a'..'z', '0'..'9', '#', '-'] then
    begin
      IsBoundary := (StartPos > 0) and (PrevCh in ['a'..'z']) and (Ch in ['A'..'Z']);
      if IsBoundary then
      begin
        Tokens.Add(LowerCase(Copy(S, StartPos, I - StartPos)));
        StartPos := I;
      end
      else if StartPos = 0 then
        StartPos := I;
    end
    else
    begin
      if StartPos > 0 then
      begin
        Tokens.Add(LowerCase(Copy(S, StartPos, I - StartPos)));
        StartPos := 0;
      end;
    end;
    PrevCh := Ch;
  end;
end;

function LookupKeyword(Tokens: TStringList; const Map: array of TKeywordPair): string;
var
  I, J: Integer;
begin
  Result := '';
  // Prefer matches closer to the end (filename over parent folder)
  for I := Tokens.Count - 1 downto 0 do
  begin
    for J := Low(Map) to High(Map) do
    begin
      if Tokens[I] = Map[J].Token then
      begin
        Result := Map[J].Canonical;
        Exit;
      end;
    end;
  end;
end;

function TryParseMusicalKey(const S: string): string;
var
  RE: TRegExpr;
  Note, Acc, Mode: string;
begin
  Result := '';
  RE := TRegExpr.Create('(^|[^A-Za-z0-9])([A-G])([#b]?)(min|minor|m|maj|major)?([^A-Za-z0-9]|$)');
  try
    RE.ModifierI := False;
    if RE.Exec(S) then
    begin
      Note := UpperCase(RE.Match[2]);
      Acc := RE.Match[3];
      Mode := LowerCase(RE.Match[4]);
      if (Mode = 'm') or (Mode = 'min') or (Mode = 'minor') then
        Result := Note + Acc + ' Minor'
      else if (Mode = 'maj') or (Mode = 'major') then
        Result := Note + Acc + ' Major'
      else if Acc <> '' then
        Result := Note + Acc + ' Major';
    end;
  finally
    RE.Free;
  end;
end;

function TryParseBPM(const S: string): Single;
var
  RE: TRegExpr;
  Val: Integer;
begin
  Result := 0.0;
  RE := TRegExpr.Create('(^|[^0-9])([0-9]{2,3})\s*bpm([^A-Za-z0-9]|$)');
  try
    RE.ModifierI := True;
    if RE.Exec(S) then
    begin
      Val := StrToIntDef(RE.Match[2], 0);
      if (Val >= 40) and (Val <= 220) then
      begin
        Result := Val;
        Exit;
      end;
    end;

    RE.Expression := '(^|[_\-\s])(7[0-9]|8[0-9]|9[0-9]|1[0-7][0-9])([_\-\s]|$)';
    if RE.Exec(S) then
    begin
      Val := StrToIntDef(RE.Match[2], 0);
      if (Val >= 70) and (Val <= 179) then
        Result := Val;
    end;
  finally
    RE.Free;
  end;
end;

function ParseSampleMetadata(const FullPath, FileName: string;
  HasSmplLoop: Boolean; DurationMs: Integer): TParsedSampleMetadata;
var
  Tokens: TStringList;
  BaseName: string;
  I: Integer;
  T: string;
begin
  Result.Genre := '';
  Result.Instrument := '';
  Result.MusicalKey := '';
  Result.BPM := 0.0;
  Result.SampleType := stUnknown;

  BaseName := ChangeFileExt(FileName, '');
  Tokens := TStringList.Create;
  try
    TokenizeString(ExtractFilePath(FullPath), Tokens);
    TokenizeString(BaseName, Tokens);

    Result.Instrument := LookupKeyword(Tokens, INSTRUMENT_MAP);
    Result.Genre := LookupKeyword(Tokens, GENRE_MAP);

    // Try filename first for key & BPM, then full path
    Result.MusicalKey := TryParseMusicalKey(BaseName);
    if Result.MusicalKey = '' then
      Result.MusicalKey := TryParseMusicalKey(FullPath);

    Result.BPM := TryParseBPM(BaseName);
    if Result.BPM <= 0 then
      Result.BPM := TryParseBPM(FullPath);

    // Loop vs One-Shot detection
    for I := Tokens.Count - 1 downto 0 do
    begin
      T := Tokens[I];
      if (T = 'loop') or (T = 'loops') or (T = 'lp') or (T = 'groove') or (T = 'toploop') then
      begin
        Result.SampleType := stLoop;
        Break;
      end
      else if (T = 'oneshot') or (T = 'one-shot') or (T = 'hit') or (T = 'hits') or (T = 'stab') or (T = 'single') then
      begin
        Result.SampleType := stOneShot;
        Break;
      end;
    end;

    if Result.SampleType = stUnknown then
    begin
      if (Pos('one_shot', LowerCase(FullPath)) > 0) or (Pos('one shot', LowerCase(FullPath)) > 0) then
        Result.SampleType := stOneShot
      else if HasSmplLoop then
        Result.SampleType := stLoop
      else if DurationMs >= 3500 then
        Result.SampleType := stLoop
      else if (DurationMs > 0) and (DurationMs < 2000) then
        Result.SampleType := stOneShot;
    end;
  finally
    Tokens.Free;
  end;
end;

function MatchesCatalogRule(const Rule: TCatalogRule;
  const FullPath, FileName: string): Boolean;
var
  TargetText, Pat: string;
  RE: TRegExpr;
begin
  Result := False;
  if Trim(Rule.Pattern) = '' then
    Exit;

  if Rule.MatchTarget = 'filename' then
    TargetText := FileName
  else if Rule.MatchTarget = 'path' then
    TargetText := ExtractFilePath(FullPath)
  else
    TargetText := FullPath;

  if Rule.IsRegex then
  begin
    RE := TRegExpr.Create(Rule.Pattern);
    try
      RE.ModifierI := True;
      Result := RE.Exec(TargetText);
    except
      Result := False;
    end;
    RE.Free;
  end
  else
  begin
    Pat := LowerCase(Trim(Rule.Pattern));
    Result := Pos(Pat, LowerCase(TargetText)) > 0;
  end;
end;

function IsCoverImageExt(const FileName: string): Boolean;
var
  Ext: string;
begin
  Ext := LowerCase(ExtractFileExt(FileName));
  Result := (Ext = '.jpg') or (Ext = '.jpeg') or (Ext = '.png');
end;

function IsArtworkOrPreviewName(const NameOrPath: string): Boolean;
var
  L: string;
begin
  L := LowerCase(NameOrPath);
  Result := (Pos('artwork', L) > 0) or (Pos('preview', L) > 0);
end;

function FindFirstImageInDir(const DirPath: string; Recursive: Boolean): string;
var
  SR: TSearchRec;
  Files, SubDirs: TStringList;
  I: Integer;
  BaseDir: string;
begin
  Result := '';
  if (DirPath = '') or (not DirectoryExists(DirPath)) then Exit;
  BaseDir := IncludeTrailingPathDelimiter(DirPath);

  Files := TStringList.Create;
  SubDirs := TStringList.Create;
  try
    if FindFirst(BaseDir + '*', faAnyFile, SR) = 0 then
    begin
      try
        repeat
          if (SR.Name = '.') or (SR.Name = '..') then Continue;
          if (SR.Attr and faDirectory) <> 0 then
          begin
            if Recursive then
              SubDirs.Add(BaseDir + SR.Name);
          end
          else if IsCoverImageExt(SR.Name) then
            Files.Add(BaseDir + SR.Name);
        until FindNext(SR) <> 0;
      finally
        FindClose(SR);
      end;
    end;

    if Files.Count > 0 then
    begin
      Files.Sort;
      Result := Files[0];
      Exit;
    end;

    if Recursive and (SubDirs.Count > 0) then
    begin
      SubDirs.Sort;
      for I := 0 to SubDirs.Count - 1 do
      begin
        Result := FindFirstImageInDir(SubDirs[I], True);
        if Result <> '' then Exit;
      end;
    end;
  finally
    Files.Free;
    SubDirs.Free;
  end;
end;

function FindFirstImageInArtworkOrPreviewSubdirs(const DirPath: string; Recursive: Boolean): string;
var
  SR: TSearchRec;
  PriorityDirs, OtherDirs: TStringList;
  I: Integer;
  BaseDir: string;
begin
  Result := '';
  if (DirPath = '') or (not DirectoryExists(DirPath)) then Exit;
  BaseDir := IncludeTrailingPathDelimiter(DirPath);

  PriorityDirs := TStringList.Create;
  OtherDirs := TStringList.Create;
  try
    if FindFirst(BaseDir + '*', faAnyFile, SR) = 0 then
    begin
      try
        repeat
          if (SR.Name = '.') or (SR.Name = '..') then Continue;
          if (SR.Attr and faDirectory) <> 0 then
          begin
            if IsArtworkOrPreviewName(SR.Name) then
              PriorityDirs.Add(BaseDir + SR.Name)
            else if Recursive then
              OtherDirs.Add(BaseDir + SR.Name);
          end;
        until FindNext(SR) <> 0;
      finally
        FindClose(SR);
      end;
    end;

    PriorityDirs.Sort;
    for I := 0 to PriorityDirs.Count - 1 do
    begin
      Result := FindFirstImageInDir(PriorityDirs[I], True);
      if Result <> '' then Exit;
    end;

    if Recursive then
    begin
      OtherDirs.Sort;
      for I := 0 to OtherDirs.Count - 1 do
      begin
        Result := FindFirstImageInArtworkOrPreviewSubdirs(OtherDirs[I], True);
        if Result <> '' then Exit;
      end;
    end;
  finally
    PriorityDirs.Free;
    OtherDirs.Free;
  end;
end;

function FindCoverImageForFolder(const FolderPath, StopAtRootPath: string): string;
var
  CurDir, NextDir, StopDir: string;
begin
  Result := '';
  if Trim(FolderPath) = '' then Exit;
  CurDir := ExcludeTrailingPathDelimiter(ExpandFileName(FolderPath));
  if Trim(StopAtRootPath) <> '' then
    StopDir := ExcludeTrailingPathDelimiter(ExpandFileName(StopAtRootPath))
  else
    StopDir := CurDir;

  // Priority 1: first jpg/png under a path containing "artwork" or "preview"
  while CurDir <> '' do
  begin
    if IsArtworkOrPreviewName(ExtractFileName(CurDir)) then
    begin
      Result := FindFirstImageInDir(CurDir, True);
      if Result <> '' then Exit;
    end;

    Result := FindFirstImageInArtworkOrPreviewSubdirs(CurDir, False);
    if Result <> '' then Exit;

    if SameText(CurDir, StopDir) then
      Break;
    NextDir := ExcludeTrailingPathDelimiter(ExtractFileDir(CurDir));
    if (NextDir = CurDir) or ((Length(NextDir) <= 3) and (Pos(':', NextDir) > 0)) then
      Break;
    CurDir := NextDir;
  end;

  // Also check nested artwork/preview folders under the library root
  if DirectoryExists(StopDir) then
  begin
    Result := FindFirstImageInArtworkOrPreviewSubdirs(StopDir, True);
    if Result <> '' then Exit;
  end;

  // Priority 2: fallback to first jpg/png found (current folder up to root, then root tree)
  CurDir := ExcludeTrailingPathDelimiter(ExpandFileName(FolderPath));
  while CurDir <> '' do
  begin
    Result := FindFirstImageInDir(CurDir, False);
    if Result <> '' then Exit;

    if SameText(CurDir, StopDir) then
      Break;
    NextDir := ExcludeTrailingPathDelimiter(ExtractFileDir(CurDir));
    if (NextDir = CurDir) or ((Length(NextDir) <= 3) and (Pos(':', NextDir) > 0)) then
      Break;
    CurDir := NextDir;
  end;

  if DirectoryExists(StopDir) then
    Result := FindFirstImageInDir(StopDir, True);
end;

function FindCoverPngForFolder(const FolderPath, StopAtRootPath: string): string;
begin
  Result := FindCoverImageForFolder(FolderPath, StopAtRootPath);
end;

function IsSupportedAudioExt(const Ext: string): Boolean;
var
  L: string;
begin
  L := LowerCase(Ext);
  Result := (L = '.wav') or (L = '.mp3') or (L = '.flac') or (L = '.ogg') or (L = '.aiff') or (L = '.aif');
end;

end.
