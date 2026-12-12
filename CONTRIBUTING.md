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
   - **Android, macOS and iOS** use Flutter and native integrations in `lib/`, `android/`, `macos/`, `ios/` and `test/`.
4. **Verify locally** before opening a Pull Request:
   ```powershell
   # Windows Python checks
   python -m venv .venv
   .\.venv\Scripts\python.exe -m pip install -r requirements.txt
   $env:QT_QPA_PLATFORM = "offscreen"
   .\.venv\Scripts\python.exe -m pytest -v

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

## Test data and builds

Keep local test outputs in `build/` and distributable packages in `dist/`. Both are ignored. Use synthetic data in committed tests. Avoid committing credentials, meeting folders, downloaded models or signing files.

Flutter PDF tests use Poppler's `pdftotext` on Linux and macOS. On Windows they can use the project Python environment with Qt PDF. The optional live speech test needs the local ASR, VAD and speaker models and Windows speech voices. Set `ECHONOTE_TEST_WAV` to an optional three-minute WAV fixture with at least five segments mentioning EchoNote, a meeting or a dashboard.

| Platform | Local package command |
| --- | --- |
| Windows | `./scripts/build_windows_py_exe.ps1` |
| Android | `flutter build apk --release` |
| macOS | `flutter build macos --release` |
| iOS | `flutter build ios --release --no-codesign` |

## Delivering an update

The release workflow uses its run number multiplied by 100 as the build number in the Windows installer, Android packages and Apple builds. The GitHub release description includes the matching `<!-- echonote-build:NUMBER -->` line. Preserve this line if manually editing a release or replacing its assets. A code push alone does not publish an update. Publish all packages from the same workflow run.

On startup a newer released build prompts the user. Windows verifies the installer digest and restarts after installation. Android downloads the universal APK, checks its digest and requests the system installer. The signer and application ID must match the installed app. Configure the existing release key in the Actions secrets `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASS`, `ANDROID_KEY_ALIAS`, and `ANDROID_KEY_PASS`. macOS verifies the downloaded ZIP and app signature, replaces the writable installed bundle and relaunches. Install the updater-enabled version once to receive future prompts.

For iPhone distribution, configure the repository variable `ECHONOTE_IOS_UPDATE_URL` with the app’s TestFlight invitation or App Store URL. Configure `IOS_CERT_BASE64`, `IOS_CERT_PASSWORD`, `IOS_PROFILE_BASE64`, `ASC_KEY_ID`, `ASC_ISSUER` and `ASC_PRIVATE_KEY_BASE64` in Actions. Use an Apple Distribution certificate and the app-specific App Store provisioning profile. The optional distribution job signs the published build and uploads it to App Store Connect. Assign the relevant TestFlight group or release the approved version through the App Store. Public App Store updates require a new marketing version where Apple requires it. An unsigned, sideloaded IPA uses its original installation channel.
