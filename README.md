# EchoNote

EchoNote records meetings, transcribes speech on your device and creates illustrated learning guides. You can also import existing Markdown notes or media. Windows uses Python and PySide6. Android, macOS and iOS use Flutter.

## Install

Open the [latest release](https://github.com/VENKATESH7569/EchoNote/releases/latest) and choose a file under **Assets**. The source archives are for developers.

| Platform | Download | Getting started |
| --- | --- | --- |
| Windows x64 | Windows installer (.exe) | Run the installer and open EchoNote from Start. For the portable ZIP, extract the entire folder before starting EchoNote.exe. |
| Android | Android-arm64.apk or Android-universal.apk | Use the universal APK if you are unsure which architecture your device uses. Confirm installation when Android prompts you. |
| macOS 13+ | macOS.dmg or macOS.zip | Move EchoNote to Applications. The current build is ad hoc signed. Grant microphone and system audio access as needed. |
| iOS 15+ | iOS-unsigned.ipa | The package requires signing and sideloading. It cannot be installed directly from GitHub. |

Compatible Windows, Android and macOS installations check for updates when they start. The version label can stay the same when the build number changes. The unsigned iOS package requires a manual update.

## Create your first guide

1. Open **AI & Models** and download the local speech and writing models. The first download requires an internet connection and disk space for model files.
2. Choose a recording source and start the listener, or use **Upload Notes** to open a Markdown transcript. For video, select video mode to omit speaker labels.
3. Select outputs. **Full notes** and **Explanation** are enabled by default. **Summary** and **Things to do** are optional.
4. Stop and save. You can start another meeting after the transcript is saved. Keep EchoNote open until background generation finishes. Open **Meetings** to find your files and manage speaker names.

The illustrated guide is saved as `explanation.pdf`. The meeting folder also contains a Markdown preview and diagram files. Enable **Also save editable DOCX** if you need an editable copy. For detailed lessons, choose **Complete Learning Document** and **Comprehensive**. Use **Technical Learning Guide** for additional code. Exercises and glossary entries are optional.

### Privacy and accuracy

Choose on-device processing for private meetings and turn off web reference images to avoid image requests. Configured cloud services receive the content they process. Use recordings only with appropriate permission. Keep transcripts, credentials and model files outside your checkout.

Local AI can make mistakes. Review important results and calculations. If generation stops before a lesson is complete, keep the transcript and retry. The app can reuse completed local chapters.

## Run from source

### Windows

Use 64-bit Python 3.11 or 3.12. In PowerShell, run these commands from the repository root.

```powershell
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
.\.venv\Scripts\python.exe launcher_py.py
```

After setup, double-click `Launch_EchoNote.bat` to start the source version. Exit any running instance from the tray first. For installer builds, install Inno Setup 6 and run `scripts/build_windows_py_exe.ps1`.

### Android, macOS and iOS

Install Flutter stable and the toolchain for your target platform. Android builds use JDK 17 and the Android SDK. Apple builds require macOS and Xcode.

```sh
flutter doctor
flutter pub get
flutter devices
flutter run -d DEVICE_ID
```

Replace `DEVICE_ID` with an ID from the device list. See [Contributing](CONTRIBUTING.md) for tests, release packaging and update configuration.

## Contributors
- **Gadige Venkatesh** ([@VENKATESH7569](https://github.com/VENKATESH7569)) — Project Creator & Maintainer
- **[@aaayushhh999](https://github.com/aaayushhh999)** — Co-Contributor

## License
Distributed under the [MIT License](LICENSE).
