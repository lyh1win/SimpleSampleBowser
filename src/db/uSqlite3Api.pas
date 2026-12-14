unit uSqlite3Api;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, DynLibs;

const
  SQLITE_OK         = 0;
  SQLITE_ERROR      = 1;
  SQLITE_BUSY       = 5;
  SQLITE_ROW        = 100;
  SQLITE_DONE       = 101;

  SQLITE_OPEN_READONLY  = $00000001;
  SQLITE_OPEN_READWRITE = $00000002;
  SQLITE_OPEN_CREATE    = $00000004;
  SQLITE_OPEN_FULLMUTEX = $00010000;

  SQLITE_STATIC    = Pointer(0);
  SQLITE_TRANSIENT = Pointer(-1);

type
  PSQLite3 = Pointer;
  PSQLite3Stmt = Pointer;
  PPUTF8Char = ^PAnsiChar;

  Tsqlite3_open_v2 = function(filename: PAnsiChar; out ppDb: PSQLite3;
    flags: Integer; zVfs: PAnsiChar): Integer; cdecl;
  Tsqlite3_close_v2 = function(db: PSQLite3): Integer; cdecl;
  Tsqlite3_busy_timeout = function(db: PSQLite3; ms: Integer): Integer; cdecl;
  Tsqlite3_errmsg = function(db: PSQLite3): PAnsiChar; cdecl;
  Tsqlite3_exec = function(db: PSQLite3; sql: PAnsiChar;
    callback: Pointer; arg: Pointer; errmsg: PPUTF8Char): Integer; cdecl;
  Tsqlite3_free = procedure(ptr: Pointer); cdecl;
  Tsqlite3_last_insert_rowid = function(db: PSQLite3): Int64; cdecl;

  Tsqlite3_prepare_v2 = function(db: PSQLite3; zSql: PAnsiChar; nByte: Integer;
    out ppStmt: PSQLite3Stmt; pzTail: PPUTF8Char): Integer; cdecl;
  Tsqlite3_step = function(pStmt: PSQLite3Stmt): Integer; cdecl;
  Tsqlite3_reset = function(pStmt: PSQLite3Stmt): Integer; cdecl;
  Tsqlite3_finalize = function(pStmt: PSQLite3Stmt): Integer; cdecl;

  Tsqlite3_bind_null = function(pStmt: PSQLite3Stmt; idx: Integer): Integer; cdecl;
  Tsqlite3_bind_int = function(pStmt: PSQLite3Stmt; idx: Integer; val: Integer): Integer; cdecl;
  Tsqlite3_bind_int64 = function(pStmt: PSQLite3Stmt; idx: Integer; val: Int64): Integer; cdecl;
  Tsqlite3_bind_double = function(pStmt: PSQLite3Stmt; idx: Integer; val: Double): Integer; cdecl;
  Tsqlite3_bind_text = function(pStmt: PSQLite3Stmt; idx: Integer; val: PAnsiChar;
    n: Integer; destructorPtr: Pointer): Integer; cdecl;
  Tsqlite3_bind_blob = function(pStmt: PSQLite3Stmt; idx: Integer; val: Pointer;
    n: Integer; destructorPtr: Pointer): Integer; cdecl;

  Tsqlite3_column_count = function(pStmt: PSQLite3Stmt): Integer; cdecl;
  Tsqlite3_column_type = function(pStmt: PSQLite3Stmt; iCol: Integer): Integer; cdecl;
  Tsqlite3_column_int = function(pStmt: PSQLite3Stmt; iCol: Integer): Integer; cdecl;
  Tsqlite3_column_int64 = function(pStmt: PSQLite3Stmt; iCol: Integer): Int64; cdecl;
  Tsqlite3_column_double = function(pStmt: PSQLite3Stmt; iCol: Integer): Double; cdecl;
  Tsqlite3_column_text = function(pStmt: PSQLite3Stmt; iCol: Integer): PAnsiChar; cdecl;
  Tsqlite3_column_blob = function(pStmt: PSQLite3Stmt; iCol: Integer): Pointer; cdecl;
  Tsqlite3_column_bytes = function(pStmt: PSQLite3Stmt; iCol: Integer): Integer; cdecl;

  Tsqlite3_enable_load_extension = function(db: PSQLite3; onoff: Integer): Integer; cdecl;
  Tsqlite3_load_extension = function(db: PSQLite3; zFile: PAnsiChar;
    zProc: PAnsiChar; pzErrMsg: PPUTF8Char): Integer; cdecl;

var
  sqlite3_open_v2: Tsqlite3_open_v2 = nil;
  sqlite3_close_v2: Tsqlite3_close_v2 = nil;
  sqlite3_busy_timeout: Tsqlite3_busy_timeout = nil;
  sqlite3_errmsg: Tsqlite3_errmsg = nil;
  sqlite3_exec: Tsqlite3_exec = nil;
  sqlite3_free: Tsqlite3_free = nil;
  sqlite3_last_insert_rowid: Tsqlite3_last_insert_rowid = nil;

  sqlite3_prepare_v2: Tsqlite3_prepare_v2 = nil;
  sqlite3_step: Tsqlite3_step = nil;
  sqlite3_reset: Tsqlite3_reset = nil;
  sqlite3_finalize: Tsqlite3_finalize = nil;

  sqlite3_bind_null: Tsqlite3_bind_null = nil;
  sqlite3_bind_int: Tsqlite3_bind_int = nil;
  sqlite3_bind_int64: Tsqlite3_bind_int64 = nil;
  sqlite3_bind_double: Tsqlite3_bind_double = nil;
  sqlite3_bind_text: Tsqlite3_bind_text = nil;
  sqlite3_bind_blob: Tsqlite3_bind_blob = nil;

  sqlite3_column_count: Tsqlite3_column_count = nil;
  sqlite3_column_type: Tsqlite3_column_type = nil;
  sqlite3_column_int: Tsqlite3_column_int = nil;
  sqlite3_column_int64: Tsqlite3_column_int64 = nil;
  sqlite3_column_double: Tsqlite3_column_double = nil;
  sqlite3_column_text: Tsqlite3_column_text = nil;
  sqlite3_column_blob: Tsqlite3_column_blob = nil;
  sqlite3_column_bytes: Tsqlite3_column_bytes = nil;

  sqlite3_enable_load_extension: Tsqlite3_enable_load_extension = nil;
  sqlite3_load_extension: Tsqlite3_load_extension = nil;

function LoadSqliteLibrary(const CustomPath: string = ''): Boolean;
function IsSqliteLoaded: Boolean;
function LoadedSqliteDllPath: string;

function SqliteStmtText(Stmt: PSQLite3Stmt; Col: Integer): string;
function SqliteStmtBlob(Stmt: PSQLite3Stmt; Col: Integer): TBytes;
procedure SqliteBindStr(Stmt: PSQLite3Stmt; Idx: Integer; const S: string);
procedure SqliteBindBytes(Stmt: PSQLite3Stmt; Idx: Integer; const Data: TBytes);

implementation

var
  GLibHandle: TLibHandle = NilHandle;
  GLoadedPath: string = '';

function TryLoadFromPath(const Path: string): TLibHandle;
begin
  Result := NilHandle;
  if Path = '' then Exit;
  Result := DynLibs.LoadLibrary(Path);
end;

function TryBindProcedures(Lib: TLibHandle): Boolean;
begin
  Pointer(sqlite3_open_v2) := GetProcedureAddress(Lib, 'sqlite3_open_v2');
  Pointer(sqlite3_close_v2) := GetProcedureAddress(Lib, 'sqlite3_close_v2');
  if sqlite3_close_v2 = nil then
    Pointer(sqlite3_close_v2) := GetProcedureAddress(Lib, 'sqlite3_close');
  Pointer(sqlite3_busy_timeout) := GetProcedureAddress(Lib, 'sqlite3_busy_timeout');
  Pointer(sqlite3_errmsg) := GetProcedureAddress(Lib, 'sqlite3_errmsg');
  Pointer(sqlite3_exec) := GetProcedureAddress(Lib, 'sqlite3_exec');
  Pointer(sqlite3_free) := GetProcedureAddress(Lib, 'sqlite3_free');
  Pointer(sqlite3_last_insert_rowid) := GetProcedureAddress(Lib, 'sqlite3_last_insert_rowid');

  Pointer(sqlite3_prepare_v2) := GetProcedureAddress(Lib, 'sqlite3_prepare_v2');
  Pointer(sqlite3_step) := GetProcedureAddress(Lib, 'sqlite3_step');
  Pointer(sqlite3_reset) := GetProcedureAddress(Lib, 'sqlite3_reset');
  Pointer(sqlite3_finalize) := GetProcedureAddress(Lib, 'sqlite3_finalize');

  Pointer(sqlite3_bind_null) := GetProcedureAddress(Lib, 'sqlite3_bind_null');
  Pointer(sqlite3_bind_int) := GetProcedureAddress(Lib, 'sqlite3_bind_int');
  Pointer(sqlite3_bind_int64) := GetProcedureAddress(Lib, 'sqlite3_bind_int64');
  Pointer(sqlite3_bind_double) := GetProcedureAddress(Lib, 'sqlite3_bind_double');
  Pointer(sqlite3_bind_text) := GetProcedureAddress(Lib, 'sqlite3_bind_text');
  Pointer(sqlite3_bind_blob) := GetProcedureAddress(Lib, 'sqlite3_bind_blob');

  Pointer(sqlite3_column_count) := GetProcedureAddress(Lib, 'sqlite3_column_count');
  Pointer(sqlite3_column_type) := GetProcedureAddress(Lib, 'sqlite3_column_type');
  Pointer(sqlite3_column_int) := GetProcedureAddress(Lib, 'sqlite3_column_int');
  Pointer(sqlite3_column_int64) := GetProcedureAddress(Lib, 'sqlite3_column_int64');
  Pointer(sqlite3_column_double) := GetProcedureAddress(Lib, 'sqlite3_column_double');
  Pointer(sqlite3_column_text) := GetProcedureAddress(Lib, 'sqlite3_column_text');
  Pointer(sqlite3_column_blob) := GetProcedureAddress(Lib, 'sqlite3_column_blob');
  Pointer(sqlite3_column_bytes) := GetProcedureAddress(Lib, 'sqlite3_column_bytes');

  Pointer(sqlite3_enable_load_extension) := GetProcedureAddress(Lib, 'sqlite3_enable_load_extension');
  Pointer(sqlite3_load_extension) := GetProcedureAddress(Lib, 'sqlite3_load_extension');

  Result := Assigned(sqlite3_open_v2) and Assigned(sqlite3_close_v2) and
            Assigned(sqlite3_busy_timeout) and Assigned(sqlite3_errmsg) and
            Assigned(sqlite3_exec) and Assigned(sqlite3_free) and
            Assigned(sqlite3_last_insert_rowid) and Assigned(sqlite3_prepare_v2) and
            Assigned(sqlite3_step) and Assigned(sqlite3_reset) and
            Assigned(sqlite3_finalize) and Assigned(sqlite3_bind_null) and
            Assigned(sqlite3_bind_int) and Assigned(sqlite3_bind_int64) and
            Assigned(sqlite3_bind_double) and Assigned(sqlite3_bind_text) and
            Assigned(sqlite3_bind_blob) and Assigned(sqlite3_column_int) and
            Assigned(sqlite3_column_int64) and Assigned(sqlite3_column_double) and
            Assigned(sqlite3_column_text) and Assigned(sqlite3_column_blob) and
            Assigned(sqlite3_column_bytes);
end;

function LoadSqliteLibrary(const CustomPath: string): Boolean;
var
  ExeDir: string;
  Candidates: array[0..3] of string;
  I: Integer;
  H: TLibHandle;
begin
  if GLibHandle <> NilHandle then
  begin
    Result := True;
    Exit;
  end;

  ExeDir := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0)));
  Candidates[0] := CustomPath;
  {$IFDEF WINDOWS}
  Candidates[1] := ExeDir + 'sqlite3.dll';
  {$IFDEF CPU64}
  Candidates[2] := 'winsqlite3.dll';
  Candidates[3] := 'sqlite3.dll';
  {$ELSE}
  Candidates[2] := 'sqlite3.dll';
  Candidates[3] := '';
  {$ENDIF}
  {$ELSE}
  Candidates[1] := ExeDir + 'libsqlite3.so';
  Candidates[2] := 'libsqlite3.so.0';
  Candidates[3] := 'libsqlite3.so';
  {$ENDIF}

  for I := 0 to High(Candidates) do
  begin
    if Candidates[I] <> '' then
    begin
      H := TryLoadFromPath(Candidates[I]);
      if H <> NilHandle then
      begin
        if TryBindProcedures(H) then
        begin
          GLibHandle := H;
          GLoadedPath := Candidates[I];
          Result := True;
          Exit;
        end
        else
          UnloadLibrary(H);
      end;
    end;
  end;

  Result := False;
end;

function IsSqliteLoaded: Boolean;
begin
  Result := GLibHandle <> NilHandle;
end;

function LoadedSqliteDllPath: string;
begin
  Result := GLoadedPath;
end;

function SqliteStmtText(Stmt: PSQLite3Stmt; Col: Integer): string;
var
  P: PAnsiChar;
  Len: Integer;
begin
  P := sqlite3_column_text(Stmt, Col);
  if P = nil then
  begin
    Result := '';
    Exit;
  end;
  Len := sqlite3_column_bytes(Stmt, Col);
  if Len <= 0 then
  begin
    Result := '';
    Exit;
  end;
  SetString(Result, P, Len);
end;

function SqliteStmtBlob(Stmt: PSQLite3Stmt; Col: Integer): TBytes;
var
  P: Pointer;
  Len: Integer;
begin
  Len := sqlite3_column_bytes(Stmt, Col);
  if Len <= 0 then
  begin
    SetLength(Result, 0);
    Exit;
  end;
  P := sqlite3_column_blob(Stmt, Col);
  SetLength(Result, Len);
  if P <> nil then
    Move(P^, Result[0], Len);
end;

procedure SqliteBindStr(Stmt: PSQLite3Stmt; Idx: Integer; const S: string);
begin
  if S = '' then
    sqlite3_bind_text(Stmt, Idx, '', 0, SQLITE_STATIC)
  else
    sqlite3_bind_text(Stmt, Idx, PAnsiChar(S), Length(S), SQLITE_TRANSIENT);
end;

procedure SqliteBindBytes(Stmt: PSQLite3Stmt; Idx: Integer; const Data: TBytes);
begin
  if Length(Data) = 0 then
    sqlite3_bind_null(Stmt, Idx)
  else
    sqlite3_bind_blob(Stmt, Idx, @Data[0], Length(Data), SQLITE_TRANSIENT);
end;

end.
