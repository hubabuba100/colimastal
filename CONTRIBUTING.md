# Contributing to Colimastal

Thank you for your interest in contributing to **Colimastal**!

## Prerequisites

- macOS 26.0 or later
- Xcode / Swift 6.2+
- [Colima](https://github.com/abiosoft/colima) and Docker CLI (`brew install colima docker docker-compose`)

## Getting Started

1. Fork and clone the repository:
   ```bash
   git clone https://github.com/<your-username>/colimastal.git
   cd colimastal
   ```
2. Run the test suite:
   ```bash
   swift test
   ```
3. Build and run the app bundle:
   ```bash
   ./Scripts/bundle_app.sh
   open build/Colimastal.app
   ```

## Project Structure

- `Sources/Colimastal/App/` — App entry point (`ColimastalApp`) and observable state (`AppState`)
- `Sources/Colimastal/Models/` — Data models for Colima, containers, Compose stacks, logs, and resources
- `Sources/Colimastal/Services/` — Docker Unix socket client (`DockerSocketClient`), CLI runner (`CLIRunner`), Colima/Compose services, and ANSI log parser
- `Sources/Colimastal/Views/` — SwiftUI views
- `Tests/ColimastalTests/` — Unit tests using Swift Testing

## Pull Request Guidelines

- Keep changes focused and minimalistic, matching the native macOS SwiftUI style.
- Add or update unit tests in `Tests/ColimastalTests/` for any new parsing, service, or model logic.
- Verify `swift test` and `./Scripts/bundle_app.sh` succeed before opening a pull request.

## License

By contributing, you agree that your contributions will be licensed under the [MIT License](LICENSE.txt).
