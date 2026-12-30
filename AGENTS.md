# Repository Guidelines — Chonk

## Architecture & Module Ownership

- `Sources/ChonkCore/`: UI-independent core library. Holds every `Sendable` model, the file-deletion safety boundary (`Safety/`), and the system measuring and scanning services (`Services/`).
- `Sources/Chonk/`: Native macOS interface in SwiftUI + AppKit (`@MainActor`), including the main `NavigationSplitView` window, the `MenuBarExtra` HUD, and `CleanScreenOverlayController`.
- `Tests/ChonkTests/`: Unit and integration tests for `PathSafetyValidator`, `WhitelistStore`, `FileDeletionExecutor`, the `AnalyzeService` treemap, `MachOUniversalInspector`, `SlimService`, `SystemStatusMonitor` Docker (with a fake engine, never the real one) and the parts of `AppState` that decide what may start or be deleted.

## Safety Invariants (must always hold)

1. **Never delete outside `FileDeletionExecutor`** (except `SlimService` cleaning up its own temporary folder, and `DockerCleaner` for what is inside Docker).
2. **Fail-closed whitelist**: if `~/.config/chonk/whitelist` exists on disk but can't be read, every deletion must stop immediately with `WhitelistError.unreadableWhitelistFile`. The same applies to `~/.config/elom/whitelist`, from the app's earlier name, while the new file doesn't exist yet. A folder that holds a protected path must not be deleted either.
3. **File identity check (`dev` + `ino` through `lstat`)**: always take a `FileIdentitySnapshot` and verify it again at the moment of deletion. Never traverse symlinks below a scanned folder.
4. **Protect user and AI data**:
   - Never touch AI coding agent sessions active in the last 24 hours.
   - In `Software` (the uninstaller), personal data (*Preferences*, *Application Support*, *Containers*) and *Group Containers* must not be preselected.
   - In `Purge`, artifacts with activity in the last 7 days must not be preselected.
5. **Restore system state on quit**: `SystemUtilitiesService.restoreSystemStateOnTermination()` must release the `IOPMAssertion` and bring `awdl0` back if it was paused. Chonk must not quit while the change to `awdl0` is still running.
6. **Never slim apps on an Intel Mac**: `SlimService` must find and change nothing there, because apps need their Intel code. Elsewhere it follows the whitelist like a deletion does, and leaves an app alone that changed while it was being copied.
7. **Docker**:
   - Every request to Docker is a case of `DockerRequest`. Never add one for volumes, and never send `force` or `v`.
   - Talk only to Docker Desktop's own socket on this Mac. Never use the `docker` command, its contexts or `DOCKER_HOST`, which can point to another machine.
   - `DockerCleaner` reads the whitelist and scans again before it removes anything, and asks which image a tag belongs to right before it removes the tag. Only the build cache may be preselected.
   - `Docker.raw`, and any folder that holds it, can only be deleted by uninstalling Docker (`DeletionRequestItem.allowsDockerData`). The user can move it, so `FileDeletionExecutor` also checks which disk image is open and looks inside folders.

## Commands

- Build debug: `swift build`
- Run tests: `swift test`
- Package `.app` bundle: `./scripts/build-app.sh release`
- Package the release `.dmg`: `./scripts/build-dmg.sh`
