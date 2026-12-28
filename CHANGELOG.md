# Changelog

Changes that people using Chonk will notice. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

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
