# Logseq

Logseq uses native SwiftUI on iOS and Kotlin/Jetpack Compose on Android, backed by an OCaml DataScript core. Build and test setup is in [CONTRIBUTING.md](CONTRIBUTING.md).

See [Mobile UX Rules](UX_RULES.md) when changing navigation, safe areas, or outliner interactions.

Follow [Mobile Performance Rules](PERFORMANCE.md) when changing code that runs during outliner editing, property interactions, or composer use on iOS or Android. This includes shared core, sync, and rendering changes.

When changing application code, use caching only when it is explicitly specified.

Follow the principle of simplicity from Rich Hickey's *Simple Made Easy*. Keep
independent concerns separate and introduce coupling only when the problem requires it.

## Testing

- Do NOT run `swift test` (xctest). It hangs indefinitely in this
  environment (an async Swift Testing case blocks on an XCTWaiter that never
  finishes), wasting many minutes per run. Do not run it.
- Validate OCaml core changes with `dune build @shared/native/runtest`.
- If a Swift compile check is needed, use `swift build --package-path apple` (build only, no test
  run) with sandbox disabled; SwiftPM's own sandbox conflicts with the agent
  sandbox.

## UI/UX pull requests

Every PR that changes UI or UX must include a before-and-after comparison video
showing the behavior before and after the change. Upload the video with GitHub
CLI's `--attach` flag and verify that it plays inline in the PR description.
Keep video files out of Git commits.

GitHub CLI introduced `--attach` in v2.99.0.

In the PR body file, put `![](/absolute/path/to/demo.mp4)` in its own paragraph.
Use the same local path for `--attach` so GitHub CLI replaces the reference with
the uploaded video.

```sh
gh pr create --body-file "$pr_body" --attach "$demo_video"
gh pr edit "$pr_number" --body-file "$pr_body" --attach "$demo_video"
```

See [Attaching files with GitHub CLI](https://docs.github.com/en/github-cli/github-cli/attaching-files-with-github-cli).

## Build system

- Use `dune build @shared/native/runtest` for core validation. The mobile entry object
  also needs platform libraries and FFI symbols supplied by the mobile build.
  Crypto protocol handling lives in `shared/src/logseq/core/platform_crypto.ml`.
  The mobile-only `logseq_crypto_call` FFI declaration lives in
  `shared/src/logseq/native_crypto.ml` so CLI builds do not require mobile symbols.
- Mobile OCaml builds use the thin `scripts/build-mobile-ocaml.sh` Dune wrapper.
  Native module membership lives in `shared/native/dune_modules/*.sexp`. Core sources
  live in `shared/src/logseq/core`; adding one needs no per-file rule.

## Cursor Cloud specific instructions

There are two Cloud Agent environment files:

- [`.cursor/environment.json`](.cursor/environment.json) — **macOS** (`"platform": "macos"`, Xcode 27.2). Use this for iOS Simulator builds, the OCaml core, and Android JVM / native arm64 work. Nested virtualization and Docker are not available on macOS.
- [`.cursor/environment.linux.json`](.cursor/environment.linux.json) — **Ubuntu** with `"virtualization": "nested"`. Use this for the OCaml core gate and the Android emulator. Point a separate Linux environment at this file in the Cloud Agents dashboard.

macOS Builds run `.cursor/base-install-macos.sh` then `.cursor/install-macos.sh` (Homebrew tools, OCaml 5.5.2 switch with opam CLI 2.6.1, Android SDK, duniverse, Dune cache, iOS Simulator OCaml toolchain, SwiftPM, Gradle). Linux Builds run the matching `.cursor/base-install-linux.sh` / `.cursor/install-linux.sh` wrappers around [`scripts/cloud-agent-install.sh`](scripts/cloud-agent-install.sh).

Do not run `swift test`. Do not switch or install Xcode in the install scripts; the environment file pins it. Do not start Android emulators or Maestro unless that stack is in scope.

The Linux-runnable surface is the OCaml core in `shared/native/` (inbox capture, DataScript model, RPC, SQLite persistence). There is no in-repo HTTP server; the app's default API is `https://api.logseq.io`. Local sync testing can explicitly override it with `http://127.0.0.1:8787` from the separate Logseq server repository.

### OCaml core

Use the pinned `5.5.2` opam switch (OCaml 5.5.2, opam CLI 2.6.1, Dune 3.24.2; see [CONTRIBUTING.md](CONTRIBUTING.md#pinned-ocaml-toolchain) for the full coordinated toolchain and do not upgrade tools independently). Create it if needed with `opam switch create 5.5.2`:

```sh
eval $(opam env --switch=5.5.2)
dune runtest
```

`dune runtest` is the lint/test/build gate here. `dune build` of `logseq_mobile_entry` looks for SQLite via a Homebrew path in `shared/native/dune`; on Linux, either skip that executable or set `LIBRARY_PATH` to your system SQLite lib dir (e.g. `/usr/lib/x86_64-linux-gnu` on Debian/Ubuntu) first.

`opam install . --deps-only` does not apply nested pins from `datascript-ocaml-native`. Pin these first (idempotent):

```sh
opam pin add -n -y melange-edn-core git+https://github.com/logseq/melange-edn.git#main
opam pin add -n -y melange-edn-native git+https://github.com/logseq/melange-edn.git#main
opam pin add -n -y melange-transit-core git+https://github.com/logseq/melange-transit.git#main
opam pin add -n -y melange-transit-native git+https://github.com/logseq/melange-transit.git#main
opam install . --deps-only --yes --with-test
```

`opam init` on this VM must use `--disable-sandboxing`. New shells need `eval $(opam env --switch=5.5.2)` unless `.bashrc` already loads it.

On macOS 26 with the Xcode 27 SDK, create the switch with `ac_cv_func_pipe2=no ac_cv_func_dup3=no` (`.cursor/base-install-macos.sh` does this). Autoconf otherwise enables `pipe2`/`dup3`, and `dune build` SIGSEGVs. `opam-monorepo pull` also crashes on that combination; macOS Cloud Agent install uses `.cursor/vendor-duniverse.py` instead.

A representative core action is the Swift FFI RPC `dispatch` / `send`, which optimistic-captures a journal block (see `shared/test/logseq/rpc_test.ml` and `dune build @shared/native/runtest`).

- Avoid O(n²) `List` patterns such as `List.concat` and repeated `List.append` on large sequences; when the project already depends on the `rrbvec` package, use `Rrbvec` vectors instead.

### iOS / Android

On a Mac (including macOS Cloud Agents), follow the [iOS setup guide](CONTRIBUTING.md#ios) to build and run the app. Native core builds (`scripts/build-mobile-ios-*.sh`, `scripts/build-android-native.sh`) bootstrap their own cross toolchains under `_build/` via the `scripts/bootstrap-*.sh` helpers. Android emulator tests belong on the Linux environment with nested virtualization, not on macOS.
