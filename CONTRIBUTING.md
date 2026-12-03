# Contributing to EchoNote

Thank you for helping improve **EchoNote**! This project is open-source under the MIT License, and all community contributions are reviewed via Pull Requests before being merged into `main`.

## Contribution Workflow

1. **Fork** the repository (`VENKATESH7569/EchoNote`) to your own GitHub account.
2. **Create a feature branch** from `main`:
   ```bash
   git checkout -b feat/your-improvement
   ```
3. **Make your changes** cleanly and keep them focused on one feature or fix:
   - **Windows Desktop Edition**: Python (`src/echonote/`), tests (`tests/`)
   - **Android Edition**: Flutter/Dart + Kotlin (`lib/`, `android/`, `test/`)
4. **Verify locally** before opening a Pull Request:
   ```powershell
   # Windows Python checks
   pip install -r requirements.txt
   $env:QT_QPA_PLATFORM = "offscreen"
   pytest -v

   # Flutter / Android checks
   flutter pub get
   flutter analyze
   flutter test
   ```
5. **Open a Pull Request** targeting `main`, describing what changed, why, and how it was tested.
   - Automated CI runs both `pytest` (Windows Python) and `flutter analyze` + `flutter test` (Android) plus binary builds on every PR.

## Areas We Welcome Contributions
- Speaker diarization tuning & embedding model presets
- Offline/local LLM & STT model integrations
- Fluent UI/UX refinements for Windows and Material UI for Android
- Bug fixes, automated tests, and documentation improvements
