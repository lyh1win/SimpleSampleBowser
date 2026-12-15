# Simple Sample Browser

simple sample bowser is a build with AI but no AI , offline folder base sample manager. Loopcloud was the best sample manager both best at handle large local library and sample search bowser. But it is only avaliable for subcription now. ADSR sample manager cant handle my large local library , they have update it and it is still free. But it still cant handle my large local library. There are other AI base sample manager but they have a big problem, I have 100 kick.wav sample and the structured folder already contained the info of the sample. AI base sample manager simply discard the folder info and show me kick.wav 100 time with their own recommandation wihch is not what I need.

The goal of simple sample bowser is provide a AI Free, local folder and path base sample manager and will not fall apart if you have a multi TB sample library.

To enable MP3 preview:

Place bass.dll (Win64, from [https://www.un4seen.com/](https://www.un4seen.com/)) or libbass.so (Linux64) in the same folder as SampleBrowser.exe / SampleBrowser and restart (or select Auto (Prefer BASS) in Settings → Sound Engine). That unlocks:

This project build with Gemini Neon.

## Features

- **Zero-Setup Embedded SQLite (`library.db`)**: WAL mode, `FTS5` path/filename search, and packed `Float32` vector embeddings (`64-dim` acoustic + `256-dim` text/tag). Automatically uses `vec0.dll` / `vec0.so` (`sqlite-vec`) when present, with an automatic built-in native Pascal cosine fallback.

- **Drag & Drop Folders or Files**: Drop entire sample packs or individual audio files onto the browser window (or use `+ Add Samples...`).

- **Folder-Organized Browser (`TVirtualStringTree`)**: Expandable `/ROOT/<Pack>/<Subfolder>` hierarchy with `NAME`, `PATH`, `CATALOG`, `TYPE`, `GENRE`, `INSTRUMENT`, `KEY`, `BPM`, and `TIME` columns. Right-click any folder to **Resync Folder**, or click **Resync All** in the header to scan new/updated/deleted samples across all root paths.

- **Rich Search & Faceted Filters**: Search by path/filename or semantic vector query, and filter by **Instrument**, **Genre**, **Catalog**, **Loop / One-Shot**, **Format**, **Musical Key**, and **BPM Range**.

- **Auto-Catalog & Metadata Tagging**: Automatically assigns catalogs from top-level folder names and customizable path/filename rules (`Catalog Rules`), and parses genre, instrument, key, BPM, and loop/one-shot type.

- **Library Cover Art Preview**: Automatically resolves the first `.jpg`/`.jpeg`/`.png` under any `artwork` or `preview` subfolder (or falls back to the first `.jpg`/`.png` in the library folder) and displays it in both the bottom-left preview deck and right-hand inspector.

- **Audio Preview & Interactive Waveform**: Built-in pure-Pascal WAV playback (`winmm` on Windows, `libpulse-simple.so.0` PulseAudio/PipeWire on Linux) with automatic dynamic `bass.dll` / `libbass.so` upgrade for MP3/FLAC/OGG/AIFF and playback speed/pitch (`×2`, `/2`), plus double-buffered click-to-seek waveform preview.

## Building

### Using Lazarus IDE or `lazbuild`

All standard modes (`Win64`, `Win32`, `Linux64`) are release builds with `-O3`, smart-linking (`-CX -XX`), and stripped debug symbols (`-Xs`). Use `Win64-Debug` for DWARF3 debugging.

- **Win64 (Primary, Release)**:

- ```
C:\lazarus\lazbuild.exe --bm=Win64 src\SampleBrowser.lpi
```

- **Win64 (Debug)**:

- ```
C:\lazarus\lazbuild.exe --bm=Win64-Debug src\SampleBrowser.lpi
```

- **Win32**:

- ```
C:\lazarus\lazbuild.exe --bm=Win32 src\SampleBrowser.lpi
```

- **Linux64 (GTK2)**:

- ```
chmod +x build.sh
./build.sh          # build SampleBrowser
./build.sh --test   # build SampleBrowser + run unit tests
```

- Or directly via `lazbuild --bm=Linux64 src/SampleBrowser.lpi`.

- **Linux64 from Windows via Podman**:

- ```
podman build -t samplebrowser-linux-builder -f Containerfile.linux .
podman run --rm -v "${PWD}:/workspace" localhost/samplebrowser-linux-builder:latest bash -lc "/workspace/build.sh --test"
```

### Runtime Prerequisites

#### Windows (next to `SampleBrowser.exe`)

- **Required**: Matching-architecture `sqlite3.dll` (Win64 also falls back to Windows' built-in `winsqlite3.dll`).

- **Optional**: `vec0.dll` (`sqlite-vec`), `bass.dll` (+ `bassflac.dll`).

#### Linux & WSL (Required Packages)

Install the GTK2, SQLite, PulseAudio, and `xdg-open` runtime packages before running `bin/x86_64-linux/SampleBrowser`:

- **Ubuntu 22.04 / Debian 12 (including WSL):**

- ```
sudo apt update
sudo apt install -y libgtk2.0-0 libsqlite3-0 libpulse0 xdg-utils
```

- **Ubuntu 24.04+ (including WSL):** *(GTK2 package uses the `t64` transition name)*

- ```
sudo apt update
sudo apt install -y libgtk2.0-0t64 libsqlite3-0 libpulse0 xdg-utils
```

- **Fedora / RHEL (including WSL):**

- ```
sudo dnf install -y gtk2 sqlite-libs pulseaudio-libs xdg-utils
```

- **Arch Linux (including WSL):**

- ```
sudo pacman -S gtk2 sqlite libpulse xdg-utils
```

- **Optional Linux libraries** (next to `SampleBrowser`): `vec0.so` (`sqlite-vec`), `libbass.so` (+ `libbassflac.so`).

- **WSL / Troubleshooting:**

  - Verify all shared libraries resolve: `ldd bin/x86_64-linux/SampleBrowser | grep "not found"`

  - Ensure WSLg is active (`echo $DISPLAY` should be set, e.g. `:0`; if empty, run `wsl --update` in PowerShell and restart WSL).

## Running Unit Tests

- **Windows (Win64):**

- ```
C:\lazarus\fpc\3.2.2\bin\x86_64-win64\fpc.exe -MObjFPC -Sh -O2 -Fusrc\core -Fusrc\db -Fusrc\audio -FEtests\bin -FUtests\bin tests\TestCoreAndSqlite.lpr
tests\bin\TestCoreAndSqlite.exe
```

- **Linux:**

- ```
./build.sh --test
```

