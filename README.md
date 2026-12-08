# EchoNote

EchoNote is an open-source **AI Meeting Assistant & Offline Note-Taker** for **Windows** (Python + PySide6 Fluent UI), **Android** (Flutter + Kotlin), **macOS** (Flutter + Swift / `ScreenCaptureKit`), and **iOS** (Flutter + Swift / `AVAudioEngine`). It listens quietly in the background, separates distinct speakers by voice in real time, transcribes accurately offline using deep learning speech models, and creates a content-named folder with the outputs you select. **Full notes** and **Explanation** are enabled by default. Enable **Summary** or **Things to do** in the listener to add them. Available outputs include:

1. `01_Full_Meeting_Notes.md` — Color-coded, timestamped, speaker-attributed transcript (`Person 1`, `Person 2`, or real assigned names) + continuous notes
2. `02_Meeting_Summary.md` — Executive summary, key topics discussed, and decisions made
3. `03_Important_Points_And_Todos.md` — Highlighted key takeaways, owner-attributed `- [ ]` action items, and risks/blockers
4. `explaination.docx` *(plus `explaination.md` + `diagrams/*.png`)* — Standalone simple-English visual concept guide covering every subject topic with high-resolution diagrams, before/after tables, step-by-step mechanisms, worked examples, and practice exercises (also supports **Upload Notes `.md`** -> `explaination.docx`)

---

After Stop & Save writes the full transcript, you can start another meeting while EchoNote generates the previous guide. Keep EchoNote running until the guide appears in Meetings.

## Key Features (Windows + Android + macOS + iOS — v1.0.3)

- **Real-Time Neural Speaker Diarization & Manage Speakers (Windows + Android + macOS + iOS)**:
  - Automatically detects speakers by voice (`Person 1`, `Person 2`, ...) using **NVIDIA NeMo TitaNet-Large** (`0.66% EER`) multi-exemplar clustering + post-meeting global agglomerative cluster merging (prevents same-speaker duplicate labels).
  - Post-meeting **Manage Speakers** prompt + per-segment speaker reassignment globally updates all generated files (`01`, `02`, `03`, and `explaination.docx`) cleanly.
- **Offline lesson writing and optional AI providers**
  - The Python desktop app defaults to NVIDIA Nemotron 3.5 Bolt E4B for new installations. Its text-only GGUF is 6.18 GB. Existing model selections are retained. The Flutter client defaults to the smaller Nano 4B. Each meeting records the engine that produced its analysis. NVIDIA NIM, Gemini, Groq and Ollama are available through their respective settings.
- **Two Switchable Modes (`Meeting Notes Taker` & `Video / YouTube Note-Taker`)**:
  - Switch cleanly between speaker-attributed meetings and speaker-free **Video / YouTube Note-Taker** (supports live playback, `.mp4`/`.mkv`/`.webm`/`.wav` files, and YouTube URLs on Windows).
- **Flush UI Library**: One-click **Flush UI** clears all displayed meeting/video items from the app sidebar without deleting any saved folders or files from disk.
- **Offline English speech recognition**:
  - Auto-selects and downloads **NVIDIA Parakeet TDT 0.6B v2** + **Silero VAD** + **TitaNet-Large**, alongside optional **Groq Whisper** boost.
- **Strict Audio Source Control & Background Tray**:
  - Switch cleanly between **System Audio Only (Mic OFF)**, **System Audio + Microphone**, or **Microphone Only** via non-blocking WASAPI loopback (`PyAudioWPatch`).
  - **Pause / Resume** recording without ending the meeting, and minimize/restore effortlessly from the Windows **System Tray** (or re-launching the app).

---

## Download & Run Directly (Windows, Android, macOS, iOS)

Download pre-built binaries directly from [GitHub Releases](https://github.com/VENKATESH7569/EchoNote/releases):

- **Windows installer** — Run `EchoNote-v1.0.3-Windows-x64.exe` once, then open EchoNote from Start. The installer adds the app and its dependencies to your user profile.
- **Windows (Portable `.zip`)**: Download `EchoNote-v1.0.3-Windows-x64-Portable.zip`, unzip, and run `EchoNote.exe` to launch the portable app.
- **Android (`.apk`)**: Download `EchoNote-v1.0.3-Android-arm64.apk` (recommended) or `EchoNote-v1.0.3-Android-universal.apk`.
- **macOS (`.dmg` / `.zip`, macOS 13.0+)**:
  - **Recommended Zero-Quarantine Terminal Install** *(bypasses Safari/Chrome browser Gatekeeper quarantine on unsigned open-source builds)*:
    ```bash
    curl -L -o /tmp/EchoNote.zip "https://github.com/VENKATESH7569/EchoNote/releases/latest/download/EchoNote-v1.0.3-macOS.zip"
    ditto -x -k /tmp/EchoNote.zip /Applications && xattr -cr /Applications/EchoNote.app && open /Applications/EchoNote.app
    ```
  - **Or via `.dmg`**: Drag **EchoNote.app** into **Applications**, then open **System Settings -> Privacy & Security -> Open Anyway** (or run `xattr -cr /Applications/EchoNote.app`). Grant **Microphone** and **Screen & System Audio Recording** for Zoom/Teams/Meet loopback.
- **iOS (Unsigned `.ipa`, iOS 15.0+)**: Download `EchoNote-v1.0.3-iOS-unsigned.ipa` and install via AltStore, Sideloadly, or Xcode signing (supports offline transcription, TitaNet diarization, Nemotron 3 Ultra / Nano 4B, and background microphone recording).

---

## Security & Privacy Architecture

- **Encrypted API Key Vaults**: Saved optional API keys (`NVIDIA NIM`, `Gemini`, `Groq`) are never stored in plaintext config JSON — encrypted at rest via **Windows DPAPI** (`crypt32.dll`), **Android KeyStore (`AES/GCM/NoPadding`)**, and **Apple Keychain** (`kSecClassGenericPassword`), with a one-click **Wipe Saved API Keys** button in **AI & Models**.
- **Strict Network & URL Hardening**: Enforces HTTPS (`verify=True`, Android `networkSecurityConfig`, Apple `NSAppTransportSecurity`), trusted host allowlists for model downloads, SSRF/loopback/private-IP blocking on remote video URLs, and header-based Gemini authentication (`x-goog-api-key`).
- **Archive & Release Integrity**: Blocks Zip-Slip / Tar-Slip and symlink escapes during model extraction, enables R8 code obfuscation on release Android APKs (`allowBackup="false"`), bundles Apple `PrivacyInfo.xcprivacy` manifests, and publishes `EchoNote-<version>-SHA256SUMS.txt` on every release.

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

### Android, macOS & iOS (Flutter + Native Kotlin / Swift — `lib/`, `android/`, `macos/`, `ios/`)
```bash
flutter pub get
flutter analyze
flutter test
# Android:
powershell -ExecutionPolicy Bypass -File scripts\build_android_apk.ps1
# macOS (run on Mac, macOS 13+):
flutter build macos --release
# iOS (run on Mac with Xcode, iOS 15+):
flutter build ios --release --no-codesign
```

---

## Contributing
Read [CONTRIBUTING.md](CONTRIBUTING.md) and open a Pull Request against `main`.

## Contributors
- **Gadige Venkatesh** ([@VENKATESH7569](https://github.com/VENKATESH7569)) — Project Creator & Maintainer
- **[@aaayushhh999](https://github.com/aaayushhh999)** — Co-Contributor

## License
Distributed under the [MIT License](LICENSE).
