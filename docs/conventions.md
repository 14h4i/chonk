# Conventions

## Tools and versions

- Language: **Swift 6.0+** with strict concurrency.
- Target: **macOS 14.0 (Sonoma) or later**, native on Apple silicon (`arm64`) and Intel (`x86_64`).
- Dependencies: **no third-party packages**, to keep builds fast and the app small (about 10 MB for both architectures).

## Standard commands

```bash
# Check types and concurrency
swift build

# Run the whole test suite
swift test

# Package dist/Chonk.app
./scripts/build-app.sh release

# Package the app and dist/Chonk-<version>.dmg for a GitHub release
./scripts/build-dmg.sh
```

A `release` build contains both architectures and needs the full Xcode app, not only the Command Line Tools. A `debug` build targets the current Mac only.

## Interface

- Text in the app is English, in short sentences and sentence case. Jokes about cats and boxes belong only in titles and empty states. Buttons, warnings and errors say plainly what will happen.
- Take colors from `ChonkTheme` so both light and dark work. Don't hard-code colors in a screen, except in the disk map and the full-screen tools. The smallest text size is 11.
- Movement must stop when the system has Reduce Motion turned on. `Spinner` and the system spinner keep going, because they only fade.
- A button whose work takes time gets `isBusy`, which shows a spinner and ignores clicks. Work with several steps reports them through `ProgressHandler`. Anything that removes files, changes apps or repairs macOS starts with `beginCleanup`, so only one runs at a time.
- Every icon must exist on macOS 14, the oldest version Chonk supports. A newer one shows nothing there, without an error. A test checks this.
- The icon source is `Resources/AppIcon.svg`. After changing it, export the PNG sizes into an `.iconset` folder, run `iconutil -c icns` and replace `Resources/AppIcon.icns`. The packaging script only copies that file.

## Code

- Every type passed through `Task.detached` must be `Sendable`.
- Keep **scanning (read-only discovery)** fully separate from **deletion (`FileDeletionExecutor`, and `DockerCleaner` for Docker)**.
- Ask for administrator rights only through the standard macOS dialog (`ShellRunner.runWithAdminPrompt`), and only when the user clicks an action labelled `Admin / Touch ID`. Never install a root helper that runs in the background.
- Deleting as an administrator is allowed only in the locations listed in `PathSafetyValidator.validateForAdministratorDeletion`.
- In SwiftUI, loop over elements that have an ID and get checkboxes from `state.selection(_:_:)`. Don't use `ForEach(array.indices)` or `$array[idx]`: SwiftUI can read an old row after the array shrinks and crash the app.
