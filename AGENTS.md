# Repository Guidelines — Chonk

## Architecture & Module Ownership

- `Sources/ChonkCore/`: UI-independent core library. Holds every `Sendable` model, the file-deletion safety boundary (`Safety/`), and the system measuring and scanning services (`Services/`).
- `Sources/Chonk/`: Native macOS interface in SwiftUI + AppKit (`@MainActor`), including the main `NavigationSplitView` window, the `MenuBarExtra` HUD, and `CleanScreenOverlayController`.
- `Tests/ChonkTests/`: Unit and integration tests for `PathSafetyValidator`, `WhitelistStore`, `FileDeletionExecutor`, the `AnalyzeService` treemap, `MachOUniversalInspector`, `SlimService` and `SystemStatusMonitor`.

## Safety Invariants (must always hold)

1. **Never delete outside `FileDeletionExecutor`** (except `SlimService` cleaning up its own temporary folder).
2. **Fail-closed whitelist**: if `~/.config/chonk/whitelist` exists on disk but can't be read, every deletion must stop immediately with `WhitelistError.unreadableWhitelistFile`. The same applies to `~/.config/elom/whitelist`, from the app's earlier name, while the new file doesn't exist yet. A folder that holds a protected path must not be deleted either.
3. **File identity check (`dev` + `ino` through `lstat`)**: always take a `FileIdentitySnapshot` and verify it again at the moment of deletion. Never traverse symlinks below a scanned folder.
4. **Protect user and AI data**:
   - Never touch AI coding agent sessions active in the last 24 hours.
   - In `Software` (the uninstaller), personal data (*Preferences*, *Application Support*, *Containers*) and *Group Containers* must not be preselected.
   - In `Purge`, artifacts with activity in the last 7 days must not be preselected.
5. **Restore system state on quit**: `SystemUtilitiesService.restoreSystemStateOnTermination()` must release the `IOPMAssertion` and bring `awdl0` back if it was paused.
6. **Never slim apps on an Intel Mac**: `SlimService` must find and change nothing there, because apps need their Intel code.

## Commands

- Build debug: `swift build`
- Run tests: `swift test`
- Package `.app` bundle: `./scripts/build-app.sh release`
- Package the release `.dmg`: `./scripts/build-dmg.sh`
