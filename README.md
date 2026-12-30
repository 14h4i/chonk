# Chonk

**Boxes go. Cats stay.**

[Tiếng Việt](README.vi.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/overview-dark.png">
  <img src="docs/images/overview-light.png" alt="Chonk's Overview: four cats sitting in cardboard boxes, one each for Caches, AI tools, Projects and Installers">
</picture>

Chonk is a free, open-source app that cleans up and monitors your Mac. Junk sits in four cardboard boxes, each with its own cat. The more junk, the bigger the box and the chonkier the cat. Clean up, and the boxes fold flat while the cats stay.

It is a native app written in Swift, with no web views and no third-party packages.

> **Beta.** Chonk moves files to Trash by default, but check the list before you clean and keep a backup.

## Install

Chonk needs **macOS 14 or later**, on Apple silicon or Intel. The automated tests pass on an Intel Mac, but nobody has used the app on one for long yet.

1. Download the latest `.dmg` from [Releases](../../releases), open it and drag Chonk to Applications.
2. Open Chonk from Applications. macOS blocks it the first time, because the beta isn't notarized by Apple.
3. Go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.

If you'd rather not open an app that isn't notarized, [build it yourself](#build-from-source).

## What it does

**Clean up**

- **Overview** checks all four boxes at once and cleans them with one button.
- **Caches**: app caches, logs, browser caches (never cookies, logins or profiles), developer tools such as Xcode, Homebrew, npm, Cargo, Go and Gradle, and leftovers from apps you removed.
- **AI tools**: caches, old versions, old sessions and models from Claude Code, Codex, Cursor, OpenCode, Gemini CLI, Ollama, LM Studio and Hugging Face.
- **Projects**: build folders such as `node_modules`, `target`, `.build`, `dist` and `venv`. Your source code stays.
- **Installers**: disk images, packages and installer archives you may no longer need.
- **Docker**: build cache, unused images and stopped containers in Docker Desktop. Volumes are only listed, because they can hold databases.

**Apps**

- **Installed apps**: remove an app with its files, see available updates and login items.
- **Slim down**: remove Intel code from universal apps on Apple silicon.

**Mac**

- **Disk map** shows what takes up space, folder by folder.
- **Monitor** shows CPU, memory, disk, network, battery and processes.
- **Maintenance** runs common repair tasks and a quick health check.
- **Tools**: keep the screen awake, lock the keyboard to clean it, test for dead pixels, hide desktop icons, and see which app is using the microphone or camera.

A cat's face in the menu bar opens a small panel with the main numbers.

| Pick what goes | Boxes gone, cats still here |
|---|---|
| <picture>  <source media="(prefers-color-scheme: dark)" srcset="docs/images/caches-dark.png">  <img src="docs/images/caches-light.png" alt="The Caches screen, listing caches by group with checkboxes"></picture> | <picture>  <source media="(prefers-color-scheme: dark)" srcset="docs/images/cleaned-dark.png">  <img src="docs/images/cleaned-light.png" alt="The Overview after a cleanup: the boxes are flat and the cats are still there"></picture> |

## How it keeps your files safe

- Everything goes to **Trash** unless you choose otherwise. Space comes back when you empty Trash. Docker is the exception: it has no Trash, so Chonk always asks first.
- **Dry run** in Settings shows what a cleanup would do without changing any files.
- Paths you add under **Settings → Protected** are never removed, and neither is a folder that holds one. If Chonk can't read that list, it stops and removes nothing.
- Every file is checked again right before it is removed. If it changed or was replaced since the scan, Chonk skips it.
- AI sessions active in the last 24 hours are never touched. Projects changed in the last 7 days, and personal data of apps you remove, start unselected.
- Cleaning Docker never deletes volumes. They only go if you uninstall Docker and also select its app data. Chonk only works with Docker Desktop on this Mac, never with a remote server.
- Items that need an administrator are always asked about separately.
- Every cleanup is recorded in **History** and in `~/Library/Logs/chonk/operations.log`.

## Permissions

- **Full Disk Access** (optional) lets Chonk read and clean folders that macOS protects, such as Trash and the data of some apps. Turn it on in **System Settings → Privacy & Security → Full Disk Access**, then reopen Chonk. You may need to turn it on again after updating a beta.
- **App Management**: macOS may ask for this when you remove or slim down another app.
- **Administrator password**: only for items that belong to the system or another user, and for a few maintenance tasks. macOS shows its own password dialog. Chonk doesn't install a background helper.

## Privacy

Chonk has no accounts, ads or analytics, and it makes no network connections of its own. When you check for app updates, it runs Homebrew and `mas` if you have them, and those tools go online.

## Uninstall

Quit Chonk, then move `Chonk.app` to Trash. To remove its data too, delete:

- `~/.config/chonk` (your protected paths)
- `~/Library/Logs/chonk` (cleanup history)
- `~/Library/Preferences/io.github.14h4i.chonk.plist` (settings)

## Common questions

**Why didn't my free space change?** Items in Trash still take up space. Empty Trash to get it back. After cleaning Docker, macOS can take a few minutes to show the space.

**Why is an item still there after a cleanup?** Chonk shows a report with the reason, such as a locked file, a missing permission or an item that needs an administrator.

**Does it work on Intel Macs?** Yes, except Slim down, which stays off because apps there need their Intel code.

## Build from source

You need Xcode 16 or later.

```bash
swift test
```

```bash
./scripts/build-app.sh release
```

```bash
open dist/Chonk.app
```

## Contributing

Bug reports, ideas and pull requests are welcome. [Open an issue](../../issues/new/choose) or read [CONTRIBUTING.md](CONTRIBUTING.md) first. The code is explained in [docs/architecture.md](docs/architecture.md) and [docs/flows.md](docs/flows.md).

If Chonk could remove something it shouldn't, or you found a security problem, follow [SECURITY.md](SECURITY.md) instead of opening a public issue.

Changes in each version are listed in [CHANGELOG.md](CHANGELOG.md).

## Credits

Chonk's feature set is inspired by [Mole](https://github.com/tw93/Mole). Chonk is an independent project and is not affiliated with or endorsed by Mole.

## License

[GPL-3.0](LICENSE)
