unit uSearchWorker;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, SyncObjs, uTypes, uSampleRepository;

type
  TSearchWorkerResult = record
    Generation: Integer;
    Samples: TSampleArray;
    IsDuplicates: Boolean;
    ErrorMessage: string;
    Done: Boolean;
  end;

  TSearchWorker = class(TThread)
  private
    FRepo: TSampleRepository;
    FFilter: TSearchFilter;
    FLock: TCriticalSection;
    FResult: TSearchWorkerResult;
  protected
    procedure Execute; override;
  public
    constructor Create(ARepo: TSampleRepository; AGeneration: Integer;
      const AFilter: TSearchFilter; AIsDuplicates: Boolean);
    destructor Destroy; override;
    function TryGetResult(out ARes: TSearchWorkerResult): Boolean;
  end;

implementation

constructor TSearchWorker.Create(ARepo: TSampleRepository; AGeneration: Integer;
  const AFilter: TSearchFilter; AIsDuplicates: Boolean);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FRepo := ARepo;
  FFilter := AFilter;
  FLock := TCriticalSection.Create;
  FillChar(FResult, SizeOf(FResult), 0);
  FResult.Generation := AGeneration;
  FResult.IsDuplicates := AIsDuplicates;
  FResult.Done := False;
end;

destructor TSearchWorker.Destroy;
begin
  FLock.Free;
  inherited Destroy;
end;

function TSearchWorker.TryGetResult(out ARes: TSearchWorkerResult): Boolean;
begin
  FLock.Enter;
  try
    Result := FResult.Done;
    if Result then
      ARes := FResult;
  finally
    FLock.Leave;
  end;
end;

procedure TSearchWorker.Execute;
var
  Found: TSampleArray;
  Err: string;
begin
  SetLength(Found, 0);
  Err := '';
  try
    if not Terminated then
      Found := FRepo.SearchSamples(FFilter);
  except
    on E: Exception do
      Err := E.Message;
  end;

  FLock.Enter;
  try
    FResult.Samples := Found;
    FResult.ErrorMessage := Err;
    FResult.Done := True;
  finally
    FLock.Leave;
  end;
end;

end.
