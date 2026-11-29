# Colimastal

A minimalistic, Apple-native macOS desktop UI for **Colima** with **Docker** and **Docker Compose**.

![colima-logo](Branding/colimastal-logo-text-background.png)

## Features

- **Colima VM Management**: Start, stop, and restart Colima directly in the app.
- **Dashboard**: Overview of your Colima VM instances, container counts, Compose stack health, image disk usage, volumes, and quick links to running containers.
- **Containers**: View all running and stopped containers, inspect live CPU & memory and launch an interactive container shell in Terminal.
- **Live Logs**: Real-time log streaming with color rendering, timestamps toggle, auto-scroll, search, and export.
- **Docker Compose**: Auto-discovers Compose stacks with green/orange/red health indicators, stack-wide **Start**, **Stop**, **Restart**, and **Down** controls, plus drag-and-drop `compose.yml` / `docker-compose.yml` compose up.

## Requirements

- macOS 26.0 or later
- [Colima](https://github.com/abiosoft/colima) and Docker CLI (e.g. `brew install colima docker docker-compose`)
- Xcode / Swift 6.2+ (to build from source)

## Building from Source

```bash
# Run unit tests
swift test

# Build the release .app bundle
./Scripts/bundle_app.sh

# Launch the app
open build/Colimastal.app
```

## Contribution

Contributions to the project are welcome!
See contribution guidelines [here](CONTRIBUTING.md).

## Credits

- [Colima](https://github.com/abiosoft/colima)
- [Colima logo by Daniel Hodvogner](https://github.com/dhodvogner)


## License

Released under the [MIT License](LICENSE.txt).
Copyright © 2026 Huba Gergely Nagy.
