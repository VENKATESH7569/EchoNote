# Contributing to EchoNote

Thank you for helping improve **EchoNote**! This project is open-source under the MIT License, and all community contributions are reviewed via Pull Requests before being merged into `main`.

## Contribution Workflow

1. **Fork** the repository (`VENKATESH7569/EchoNote`) to your own GitHub account.
2. **Create a feature branch** from `main`:
   ```bash
   git checkout -b feat/your-improvement
   ```
3. **Make your changes** cleanly and keep them focused on one feature or fix.
4. **Verify locally** before opening a Pull Request:
   ```bash
   flutter pub get
   flutter analyze
   flutter test
   ```
5. **Open a Pull Request** targeting `main`, describing what changed, why, and how it was tested.
   - Automated CI runs `flutter analyze`, `flutter test`, and release builds for Windows & Android on every PR.
   - Maintainers will review your PR and merge approved changes into the project.

## Areas We Welcome Contributions
- Additional offline speech/LLM model presets and multilingual support
- Speaker diarization improvements
- UI/UX enhancements for Windows & Android
- Bug fixes, tests, and documentation improvements
