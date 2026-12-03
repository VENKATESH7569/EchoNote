# EchoNote

EchoNote is an open-source **AI Meeting Assistant & Offline Note-Taker** for **Windows** (Python + PySide6 Fluent UI) and **Android** (Flutter + Kotlin). It listens quietly in the background, separates distinct speakers by voice in real time, transcribes accurately offline using deep learning speech models, and creates a content-named folder with **3 structured Markdown files** for every meeting:

1. `01_Full_Meeting_Notes.md` — Color-coded, timestamped, speaker-attributed transcript (`Person 1`, `Person 2`, or real assigned names) + continuous notes
2. `02_Meeting_Summary.md` — Executive summary, key topics discussed, and decisions made
3. `03_Important_Points_And_Todos.md` — Highlighted key takeaways, owner-attributed `- [ ]` action items, and risks/blockers

---

## Key Features (Windows Edition — v1.0.2)

- **Two Switchable Modes**:
  - **Meeting Notes Taker**: Real-time **NVIDIA TitaNet-Small** speaker diarization (`Person 1`, `Person 2`, ..., no participant count needed upfront) + post-meeting **Manage Speakers** name assignment, global updates across all 3 Markdown files & exports, and per-segment speaker reassignment.
  - **Video / YouTube Note-Taker**: Paste a YouTube/video URL, import recorded video/audio files (`.mp4`, `.mkv`, `.webm`, `.mov`, `.wav`, `.mp3`, `.m4a`), or record live playback to generate complete **3-file Video Notes** without speaker/person transcript labels.
  - **Flush UI Library**: One-click **Flush UI** clears all displayed meeting/video items from the app sidebar without deleting any saved folders or Markdown files from disk.
- **Top Free Speech-to-Text Models**:
  - Defaults to **NVIDIA Parakeet TDT 0.6B v2** (offline English leader), alongside **Parakeet TDT v3**, **OpenAI Whisper Large-v3-Turbo**, **Moonshine v2 Base/Tiny EN**, and optional free-tier **Groq Whisper** boost.
- **Strict Audio Source Control & Background Tray**:
  - Switch cleanly between **System Audio Only (Mic OFF)**, **System Audio + Microphone**, or **Microphone Only** via non-blocking WASAPI loopback (`PyAudioWPatch`).
  - **Pause / Resume** recording without ending the meeting, and minimize/restore effortlessly from the Windows **System Tray** (or re-launching the app).

---

## Download & Run Directly (Windows + Android)

Download pre-built binaries directly from [GitHub Releases](https://github.com/VENKATESH7569/EchoNote/releases):

- **Windows (Standalone Single-File `.exe`)**: Download `EchoNote-<version>-Windows-x64.exe` and double-click — no Python, no Visual Studio, and no manual setup required.
- **Windows (Portable `.zip`)**: Download `EchoNote-<version>-Windows-x64-Portable.zip`, unzip, and run `EchoNote.exe` for instant startup.
- **Android (`.apk`)**: Download `EchoNote-<version>-Android-arm64.apk` (recommended) or `EchoNote-<version>-Android-universal.apk`.

---

## Running & Building from Source

### Windows (Python Desktop — `src/echonote/`)

#### Prerequisites
- Python **3.11 or 3.12** (64-bit)

#### Setup & Run
```powershell
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
.\.venv\Scripts\python.exe launcher_py.py
```

#### Run Python Test Suite
```powershell
$env:QT_QPA_PLATFORM = "offscreen"
.\.venv\Scripts\python.exe -m pytest -v
```

#### Build Standalone Windows `.exe` & Portable `.zip`
```powershell
powershell -ExecutionPolicy Bypass -File scripts\build_windows_py_exe.ps1
```

### Android (Flutter + Kotlin — `lib/` & `android/`)
```powershell
flutter pub get
flutter analyze
flutter test
powershell -ExecutionPolicy Bypass -File scripts\build_android_apk.ps1
```

---

## Contributing
Read [CONTRIBUTING.md](CONTRIBUTING.md) and open a Pull Request against `main`.

## Contributors
- **Gadige Venkatesh** ([@VENKATESH7569](https://github.com/VENKATESH7569)) — Project Creator & Maintainer
- **[@aaayushhh999](https://github.com/aaayushhh999)** — Co-Contributor

## License
Distributed under the [MIT License](LICENSE).
