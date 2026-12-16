# Deltos

Deltos is an Android notes app for e-paper displays and physical keyboards. It is a fork of [Logseq Mobile](https://github.com/logseq/mobile) and keeps its journal, outliner and page links.

The name comes from the Greek *δέλτος*, the wax writing tablet.

## Goals

- **E-paper first:** high contrast, no animations, as few screen refreshes as possible.
- **Typewriter writing:** a quiet writing surface that advances page by page instead of line by line.
- **Permanent sidebar:** optional, on the left, with pages and folders.
- **Tabs and split view:** several notes side by side, each reopening where you left it.
- **Physical keyboards:** every common action reachable without touch.

Deltos works offline without an account. Local graphs retain Logseq's SQLite data model.

## Backups and history

Open **Settings → Backups and history** to save an unencrypted ZIP backup of a
local graph and its attachments. Restoring a ZIP creates a separate graph with
a new identity and preserves the original.

Deltos maintains a one-way Markdown mirror in Logseq's mirror format and records
local Git commits after a minute of writing inactivity and when leaving the app.
**Save history now** also regenerates missing derived files. The dialog shows the
mirror's location in app-specific external storage. SQLite remains authoritative.
Use ZIP backups for a complete restore.

The Git repository has a single writer, Deltos. External tools can read its files
and commits. Diagnostics identify pages or attachments that could not be mirrored.
See [backup and history details](docs/deltos/backup-history-design.md).

## Text and cursor

Open the sidebar gear or press **Ctrl + comma** for Settings, then choose
**Text and cursor**. **Ctrl + plus/minus** changes note text size and **Ctrl + 0**
resets it. Text size (70–200%), four cursor shapes and optional blinking are saved
locally. The sidebar keeps its size. The default is a bold, steady cursor for
an e-paper display. See [editor appearance](docs/deltos/editor-appearance.md).

## Relationship to Logseq

Deltos is an independent fork maintained by [pkb.rocks](https://pkb.rocks/). It is not affiliated with or endorsed by Logseq. "Logseq" is a trademark of its owners and is used here only to name the upstream project.

We follow `logseq/mobile` closely and merge its changes regularly:

```sh
git remote add upstream https://github.com/logseq/mobile.git
git fetch upstream
git merge upstream/main
```

## Build

See [Build for Android](CONTRIBUTING.md#android). The guide comes from Logseq Mobile and still uses its names and identifiers.

## License

Deltos is licensed under the [GNU Affero General Public License v3.0](LICENSE.md), like Logseq Mobile.

Copyright © Logseq contributors. Modifications since 2026-12-15 copyright © pkb.rocks contributors.
