#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT_DIR"

BUILD_MODE="Linux64"
RUN_TESTS=0
CLEAN=0

for arg in "$@"; do
  case "$arg" in
    --test|-t)
      RUN_TESTS=1
      ;;
    --clean|-c)
      CLEAN=1
      ;;
    --help|-h)
      echo "Usage: ./build.sh [--test] [--clean]"
      echo "  --test, -t   Also compile and run unit tests (tests/TestCoreAndSqlite.lpr)"
      echo "  --clean, -c  Clean build artifacts before compiling"
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 1
      ;;
  esac
done

if ! command -v lazbuild >/dev/null 2>&1; then
  echo "Error: 'lazbuild' not found in PATH. Install Lazarus (e.g. 'sudo apt install lazarus')." >&2
  exit 1
fi

if [ "$CLEAN" -eq 1 ]; then
  echo "Cleaning Linux build directories..."
  rm -rf "$ROOT_DIR/bin/x86_64-linux" "$ROOT_DIR/lib/x86_64-linux" "$ROOT_DIR/tests/bin"
fi

mkdir -p "$ROOT_DIR/bin/x86_64-linux" "$ROOT_DIR/lib/x86_64-linux"

LPI_FILE="$ROOT_DIR/src/SampleBrowser.lpi"
EXTRA_OPTS=()
TMP_LPI=""

cleanup() {
  if [ -n "$TMP_LPI" ] && [ -f "$TMP_LPI" ]; then
    rm -f "$TMP_LPI"
  fi
}
trap cleanup EXIT

# Lazarus 2.2+ renamed virtualtreeview_package -> laz.virtualtreeview_package
if ls /usr/lib/lazarus/*/components/virtualtreeview/laz.virtualtreeview_package.lpk >/dev/null 2>&1 || \
   ls /usr/share/lazarus/*/components/virtualtreeview/laz.virtualtreeview_package.lpk >/dev/null 2>&1; then
  TMP_LPI="$ROOT_DIR/src/.SampleBrowser.linux.lpi"
  sed -e 's/virtualtreeview_package/laz.virtualtreeview_package/g' \
      -e 's|</CodeGeneration>|</CodeGeneration><Other><CustomOptions Value="-dUSE_LAZ_VT"/></Other>|g' \
      "$LPI_FILE" > "$TMP_LPI"
  LPI_FILE="$TMP_LPI"
fi

echo "Building SampleBrowser ($BUILD_MODE)..."
lazbuild --bm="$BUILD_MODE" "$LPI_FILE"

OUT_BIN="$ROOT_DIR/bin/x86_64-linux/SampleBrowser"
if [ ! -f "$OUT_BIN" ]; then
  echo "Error: Build did not produce $OUT_BIN" >&2
  exit 1
fi
chmod +x "$OUT_BIN"
echo "Build succeeded: $OUT_BIN"

if [ "$RUN_TESTS" -eq 1 ]; then
  if ! command -v fpc >/dev/null 2>&1; then
    echo "Error: 'fpc' not found in PATH; cannot compile unit tests." >&2
    exit 1
  fi
  mkdir -p "$ROOT_DIR/tests/bin"
  echo "Compiling unit tests..."
  fpc -MObjFPC -Sh -O2 -Fusrc/core -Fusrc/db -Fusrc/audio \
    -FEtests/bin -FUtests/bin "$ROOT_DIR/tests/TestCoreAndSqlite.lpr"
  echo "Running unit tests..."
  "$ROOT_DIR/tests/bin/TestCoreAndSqlite"
fi
