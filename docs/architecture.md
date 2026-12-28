# Architecture

## Layers

1. **`ChonkCore` (domain, safety and system services)**
   - Doesn't depend on SwiftUI, so it can be tested on its own with `swift test`.
   - `Models/`: Immutable data types that conform to `Sendable` and `Codable` under Swift 6 strict concurrency. `CleanupOverview` combines the selected items of the four groups and drops duplicate or nested paths, so the total never counts anything twice.
   - `Safety/`:
     - `PathSafetyValidator`: Hard-refuses SIP-protected system paths, the user's home folder itself, security keys (`.ssh`, `.gnupg`, Keychains), browser password stores, and relative or `..` paths.
     - `WhitelistStore`: Manages `~/.config/chonk/whitelist`. If that file doesn't exist, it reads `~/.config/elom/whitelist` (the app's earlier name), then `~/.config/mole/whitelist`. Fails closed if the current or earlier-name list can't be read. Rules and items are compared both as written and with symbolic links followed. `protectionReason` also refuses a folder that holds a protected path, and one it can't list when a `*` rule could match inside.
     - `OperationLogger`: Reads and writes the JSONL log at `~/Library/Logs/chonk/operations.log` (turn it off with `CHONK_NO_OPLOG=1`). On first launch it copies the history from `~/Library/Logs/elom/`.
     - `FileDeletionExecutor`: The only gateway for deletion in Clean, AI Care, Uninstall, Analyze, Purge and Installers, including the administrator path and emptying Trash.
     - `DeletionAccess`: Works out why an item can't be deleted (needs an administrator, locked or blocked by privacy protection, not enough space).
   - `Services/`:
     - `DiskMeasurement`: Reads APFS `totalFileAllocatedSizeKey` and counts hard links once by `st_ino`.
     - `SystemStatusMonitor`: An `actor` that reads Mach kernel counters, `sysctl`, `IOKit` and `getifaddrs` directly.
     - `CleanScanner`, `AICareScanner`, `SoftwareService`, `OptimizeService`, `AnalyzeService`, `PurgeScanner`, `InstallerScanner`, `SlimService`, `SystemUtilitiesService`.

2. **`Chonk` (presentation and app lifecycle)**
   - `AppState` (`@MainActor @Observable`): Coordinates background work, keeps 60 seconds of sparkline history and holds app-wide state.
   - `OverviewFlow.swift`: Scans the four cleanup groups, drives the Overview state, cleans them together and empties Trash.
   - `DeletionFlow.swift`: The shared deletion flow (confirm, report, retry) and selection bindings by ID.
   - `Views/`: Each `AppSection` is one screen in the `NavigationSplitView`, plus the `MenuBarExtra` HUD and the full-screen `CleanScreenOverlayController` window.
   - `Views/Components/`: Light and dark colors (`ChonkTheme`), cats and boxes drawn with `Shape` (`CatArt`), the empty-state frame (`BoxStageView`) and other shared parts.
