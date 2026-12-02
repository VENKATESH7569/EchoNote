# EchoNote — Free Background Meeting Listener & AI Note-Taker (Windows + Android)

**EchoNote** is an open-source, 100% free **Windows** and **Android** app that runs quietly in the background to listen to meetings, transcribe them offline using deep learning speech models, and automatically create a content-named folder containing **3 Markdown files** for every meeting:

1. `01_Full_Meeting_Notes.md` — Timestamped speaker/source-labeled transcript + continuous full notes
2. `02_Meeting_Summary.md` — Executive summary, key topics discussed, and decisions made
3. `03_Important_Points_And_Todos.md` — Highlighted key takeaways, `- [ ]` action items, and risks/blockers

## 100% Free & Portable AI Stack
- **Speech-to-Text (Offline Deep Learning)**: On-device **Sherpa-ONNX** with **Silero VAD** + your choice of **Moonshine Tiny EN (~30 MB)**, **OpenAI Whisper Tiny EN (~118 MB)**, or **Whisper Base EN (~208 MB)** — zero API costs, works offline.
- **Background Capture**:
  - **Windows**: Native C++ **WASAPI Loopback + Microphone** capture (`System Audio` + `You`) with a **System Tray** background mode.
  - **Android**: Persistent **Kotlin Foreground Service** (`AudioRecord` + optional `MediaProjection` playback capture on Android 10+) with Pause/Stop notification controls.
- **Summarization, Folder Naming & Action Items**:
  - **Local LLM (Free)**: Auto-detects **Ollama** (`http://localhost:11434` or LAN IP).
  - **Built-in Offline ML/NLP Engine (Zero Setup)**: Pure-Dart **TF-IDF + TextRank + Action/Decision/Risk Classifier** always available out-of-the-box with no internet or external models required.
  - **Optional Free Cloud APIs**: Optional user-supplied free keys for Google Gemini or Groq.

## Download & Run Directly (Windows + Android)
Download any version (`v1.0.0`, `v1.0.1`, `v2.0.0`, etc.) directly from the public [GitHub Releases](https://github.com/VENKATESH7569/EchoNote/releases) page:
- **Windows (Single-File Standalone `.exe`)**: Download `EchoNote-<version>-Windows-x64.exe` and double-click it — no zip extraction, no Visual Studio, and no external DLLs required.
- **Android (`.apk`)**: Download `EchoNote-<version>-Android-arm64.apk` (recommended for modern phones) or `EchoNote-<version>-Android-universal.apk` and install on any Android 8.0+ phone.

### Publishing New Versions (`v1.0.x`, `v2.0.0`, etc.)
Every version tag pushed to GitHub automatically builds and publishes a new public Release with versioned `.exe` and `.apk` downloads:
```powershell
git tag v1.0.2
git push origin v1.0.2
```

## Building & Running from Source

### Prerequisites
- [Flutter SDK](https://flutter.dev/) (3.50+ / Dart 3.14+)
- **Windows**: Visual Studio 2022 (*Desktop development with C++* workload) + Developer Mode enabled
- **Android**: OpenJDK 17 + Android SDK

### Quick Commands
```powershell
flutter pub get
flutter analyze
flutter test

# Build single-file standalone Windows .exe (no DLLs needed on target PC)
powershell -ExecutionPolicy Bypass -File scripts\build_windows_standalone_exe.ps1

# Build portable Windows folder & zip (includes bundled VC++ runtime DLLs)
powershell -ExecutionPolicy Bypass -File scripts\build_windows_portable.ps1

# Build Android release APKs
powershell -ExecutionPolicy Bypass -File scripts\build_android_apk.ps1
```

## Contributing
Contributions are welcome! Please read [CONTRIBUTING.md](CONTRIBUTING.md) and open a Pull Request against `main` for review.

## Contributors
- **Gadige Venkatesh** ([@VENKATESH7569](https://github.com/VENKATESH7569)) — Project Creator & Maintainer
- **[@aaayushhh999](https://github.com/aaayushhh999)** — Co-Contributor

## License
Distributed under the [MIT License](LICENSE).
