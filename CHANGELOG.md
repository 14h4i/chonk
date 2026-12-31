# Changelog

Changes that people using Chonk will notice. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

## [1.0.0] - 2026-12-31

First stable release. The app works the same as 0.10.0.

## [0.10.0] - 2026-12-30

### Added

- A Docker screen for Docker Desktop. It clears the build cache, unused images and stopped containers, always asks first, and only lists volumes. Overview shows how much space Docker uses.
- Settings has an Appearance choice: System, Light or Dark.
- Buttons show a spinner and how far they are, such as “2 of 5”, until their work is done.

### Changed

- Disk map no longer offers to delete Docker's disk image, which holds every image, container and volume. This also covers a disk image you moved, and any folder that holds it. Uninstalling Docker in Installed apps can still remove it.
- The window opens larger, so names and buttons in Installed apps are no longer cut off. A size you chose yourself is kept.
- The app details in Installed apps take less room, so more of the app's files are visible.

### Fixed

- Clicking Slim or Update twice started the work twice. Only one cleanup, uninstall, slimming, update or maintenance run works at a time now.
- Slim down ignored the protected list. It now locks a protected app, and stops when an app was updated while it was being slimmed.
- Turning Wi-Fi low latency on or off froze the window until the password was entered.
- A startup item could be switched again before its new state was shown.

## [0.9.4] - 2026-12-28

### Fixed

- A protected path had no effect when it, or the folder being cleaned, was reached through a symbolic link.

## [0.9.3] - 2026-12-28

### Fixed

- Protected paths could still be removed when you cleaned a folder that holds them. Chonk now keeps that folder and says why.
- A protected path had no effect if you typed it with a slash at the end or with different capitals. A path with `*` now also protects everything inside what it matches.

## [0.9.2] - 2026-12-28

### Changed

- Chonk now comes as a disk image: open it and drag the app to Applications.

### Fixed

- Some caches, such as SwiftPM, Yarn and CocoaPods, were listed twice in Caches, so a cache you unchecked could still be cleaned through its other row.

## [0.9.1] - 2026-12-28

### Fixed

- Dry run and the choice between Trash and deleting right away are now remembered after you quit.

## [0.9.0] - 2026-12-28

First public beta.

### Added

- Overview that checks Caches, AI tools, Projects and Installers together and cleans them with one button.
- Installed apps, Slim down, Disk map, Monitor, Maintenance and Tools.
- Menu bar panel with the main numbers.
- Dry run, protected paths, cleanup history, and Trash as the default.
- Runs on Apple silicon and Intel. Slim down is off on Intel Macs.
