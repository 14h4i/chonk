# Core flows

## 1. Safe scan and delete (Clean / AI Care / Purge / Installers / Uninstall)

1. The user clicks **Scan**. `AppState` runs the matching scanner in `Task.detached` so the interface never blocks.
2. The scanner uses `DiskMeasurement` to measure the space really allocated on APFS (`totalFileAllocatedSizeKey`) and checks `WhitelistStore`.
3. Sensitive items (Trash, expired AI sessions, personal data when uninstalling an app, project artifacts newer than 7 days) always start **unselected**.
4. When the user runs the cleanup:
   - With **Dry run** on, `FileDeletionExecutor` rechecks every safety rule, adds up the size and logs the run with `dryRun: true`, without touching the disk.
   - Otherwise it checks `WhitelistStore`, then `PathSafetyValidator`, then `FileIdentitySnapshot` (`dev` + `ino`), moves the item to Trash (`FileManager.trashItem`) or deletes it permanently, and appends a JSONL line to `~/Library/Logs/chonk/operations.log`.
   - Every deletion from the interface goes through `AppState.requestDeletion`. Permanent deletion, including emptying `~/.Trash`, always asks for confirmation first.
5. `DeletionAccess` classifies items that couldn't be deleted, and `DeletionReportSheet` shows them with the reason:
   - `needsAdministrator`: the item belongs to `root` or another user. The user clicks **Remove as Administrator** and enters the password once for the whole group. The script that runs as root compares `dev:ino` of each item again before deleting it.
   - `noSpace` / `failed`: offers permanent deletion instead of moving to Trash.
   - `blockedBySystem`: the item is locked or blocked by macOS privacy protection. Links to System Settings.
6. Items in Trash still take up disk space, so only permanent deletion counts as freed (`bytesFreed`).

### Overview

1. **Scan** runs the four scanners in parallel. If one group fails, only that group shows **Try again** and the others stay usable.
2. Box size follows the square root of the selected size. The smallest box is 0.55 of the largest.
3. **Clean** combines the selected items of the ticked groups into one `requestDeletion` (logged as `overview`). Unticking a group keeps the selection inside it.
4. Items that couldn't be deleted stay in their box. Dry run doesn't change the boxes.
5. After moving items to Trash, the screen offers **Empty Trash** (logged as `empty-trash`). It empties all of `~/.Trash`, including items Chonk didn't put there, so it always asks for confirmation.

### AI sessions (AI Care)

- `~/.claude/projects/<project>` also contains `memory/`, so the scanner only lists `<id>.jsonl` and its matching `<id>/` folder (UUID). It never deletes the whole project folder.
- A session qualifies only when **every** file in it is past the cutoff. `ActivityGuard` checks the 24-hour limit again right before deletion.

## 2. Slimming a universal app (`SlimService`)

1. On an Intel Mac, stop: apps need the Intel code.
2. Scan `/Applications` and `~/Applications` for apps that belong to the current user, aren't from Apple or the App Store, and aren't running.
3. `MachOUniversalInspector` reads the Mach-O fat header (`0xCAFEBABE` / `0xCAFEBABF`) to get the exact size of the `x86_64` code.
4. When the user confirms:
   - Copy the app to a temporary staging folder with `/usr/bin/ditto`.
   - Run `/usr/bin/lipo -remove x86_64` on the universal binaries in the copy.
   - Verify the signature strictly (`codesign --verify --deep --strict`) and with Gatekeeper (`spctl --assess`). If either fails, discard the copy and leave the original untouched.
   - Move the original app to Trash so it can be restored, then put the slimmed copy in its place.
