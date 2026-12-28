# Contributing to Chonk

Thanks for helping. Bug reports, ideas, documentation fixes and code are all welcome.

## Report a bug or suggest something

[Open an issue](../../issues/new/choose) and pick a form. Check first that nobody has reported the same thing.

If Chonk removed, or could remove, something it shouldn't, follow [SECURITY.md](SECURITY.md) instead.

## Set up

You need macOS 14 or later and Xcode 16 or later. There are no packages to install.

```bash
swift test
```

```bash
./scripts/build-app.sh release
```

The second command creates `dist/Chonk.app`. For quick checks while you work, `swift build` is enough.

## Before you change code

- Read [docs/conventions.md](docs/conventions.md) for the code and interface rules, and [docs/architecture.md](docs/architecture.md) to find your way around.
- Read the safety invariants in [AGENTS.md](AGENTS.md). Chonk deletes files, so a change that breaks one of them can't be merged.
- For a new feature or a large change, open an issue first so we can agree on the approach.

## Adding something to clean

A new cleanup target needs:

- a clear answer to "what happens if this is deleted?", such as "the app downloads it again"
- a source for that answer, like the tool's own documentation
- the right default: selected only if it rebuilds itself and holds no personal data

## Pull requests

- Keep each pull request to one change.
- Add or update tests when behavior changes. Anything that touches `Sources/ChonkCore/Safety` needs a test.
- Tests must only create and delete their own temporary files.
- Run `swift test` before you send it.
- Include light and dark screenshots for interface changes, and hide personal paths in them.
- Add a line to [CHANGELOG.md](CHANGELOG.md) if people using the app will notice the change.

By contributing, you agree that your work is released under the [GPL-3.0](LICENSE) license. Everyone taking part is expected to follow the [Code of Conduct](CODE_OF_CONDUCT.md).
