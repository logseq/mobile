# Deltos

Deltos is an Android notes app for e-paper displays and physical keyboards. It is a fork of [Logseq Mobile](https://github.com/logseq/mobile) and keeps its journal, outliner and page links.

The name comes from the Greek *δέλτος*, the wax writing tablet.

## Goals

- **E-paper first:** high contrast, no animations, as few screen refreshes as possible.
- **Typewriter writing:** a quiet writing surface that advances page by page instead of line by line.
- **Permanent sidebar:** optional, on the left, with pages and folders.
- **Tabs and split view:** several notes side by side, each reopening where you left it.
- **Physical keyboards:** every common action reachable without touch.

Deltos currently matches Logseq Mobile except for its name, application ID (`rocks.pkb.deltos`) and icon.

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
