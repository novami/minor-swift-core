# MinorSwiftCore

Shared Swift package and GitHub Actions workflows for Minor macOS apps (macOS 26+, Apple Silicon, Swift 6).

## Modules

| Module | Purpose |
|---|---|
| `MinorLog` | `Log.logger("Category")` – `os.Logger` with subsystem = bundle ID; `Diagnostics.export(to:)` writes recent logs + app/OS info |
| `MinorKeychain` | `Keychain(service:)` – generic-password get/set/remove of `Data` or `String` |
| `MinorUpdater` | `Updater` – checks GitHub Releases, verifies and installs updates |
| `MinorUI` | `MinorMetrics`, `MinorStyle` – sizes and lines of lists, `MinorTabs` – tabs of a settings window in one frame |

No external runtime dependencies.

## Updater

- Repository comes from Info.plist key `MinorUpdateRepository` (`owner/repo`).
- Queries `api.github.com/repos/<repo>/releases/latest` (drafts and pre-releases are skipped), once per hour.
- Expects asset `<AppName>-<major.minor.patch>.zip` (the bundle name without `.app`).
- The asset must be served over HTTPS from `github.com/<repo>/releases/download/`.
- Before replacing the app it checks: SHA-256 digest from GitHub (when it provides one), Developer ID signature of the same Team ID
  as the running app, same bundle ID, strictly newer version.
- Disabled for unsigned / ad-hoc builds (local Debug).
- With `automaticChecks` and `automaticInstall` (both on by default) a found update is downloaded and verified in the background and
  installed when the app quits. The app never restarts by itself. The download waits in the caches folder of the app and is verified
  again right before the swap. A failed download is tried again with the next check.
- `waiting` is the version to offer in the window of the app. `restartAndUpdate()` is the click on it: it asks `confirmRestart` (for example
  about running work), quits, installs and opens the app again. `showsReminder` is true once the running version has been out of date for
  7 days, `closeReminder()` hides the reminder until the next day.
- `isRestarting` tells an app that saves its windows to open them again. An app that opens itself again on quit calls `installOnQuit()` before that.
- The next launch tells the user that the app was updated, and once per version that an automatic install failed.
  The app passes localized texts to `presentNotices(labels:)` before `startAutomaticChecks()`.
  `installedNotes` (one item per line) lists what is new.
- A translocated app (quarantined and not moved by Finder) reports how to fix it instead of installing.
- If the app location is not writable, a click installs into `~/Applications` and starts the app from there. Only if that fails, the system asks for an administrator password. Nothing is downloaded or installed there without the click.

## Reusable workflows

| Workflow | Use from an app repository |
|---|---|
| `lint.yml` | SwiftLint `--strict` on Linux; inputs `swiftlint-version` and `swiftlint-sha256` (defaults are pinned) |
| `app-test.yml` | `xcodebuild test` and a universal Release build, skipped on pull requests from the same repository (tested locally and on `main`) unless `own-pull-requests` is on; inputs `scheme` (required), `runner`, `xcode-path`, `cache-path`, `cache-key-files`, `own-pull-requests` |
| `app-release.yml` | requires a passed `test / xctest` of the tagged commit (caller job needs `contents: write` and `checks: read`) → archive → Developer ID sign → notarize → staple → GitHub Release; same inputs as `app-test.yml`, `secrets: inherit` |
| `daily-release.yml` | once a day, at the time the caller sets, prepares, merges, tests and tags a release of what is under `Unreleased` in `CHANGELOG.md` and takes the newest patch version of this package with it (caller job needs `contents: read`, `checks: read` and `actions: write`); inputs `tools-ref` (required, the commit of this repository), `tests`, `dry-run`, secret `TEST_PR_TOKEN` |

`cache-path` caches a product built by a script (e.g. a bundled binary); `cache-key-files` is the glob whose hash is
the key. It is saved only from the default branch, a release only restores it.

Reference them by tag, e.g. `uses: novami/minor-swift-core/.github/workflows/lint.yml@<tag>`.

A dependency with a build plugin: list it in the app's `.github/trusted-package-plugins.json` as
`[{"packageIdentity": "…", "targetName": "…", "fingerprint": "<commit>"}]` after reviewing that commit.

### Secrets required in each app repository

| Secret | Content |
|---|---|
| `DEVELOPER_ID_P12` | Developer ID Application certificate + key, `.p12` as base64 |
| `DEVELOPER_ID_P12_PASSWORD` | `.p12` password |
| `ASC_KEY_ID` | App Store Connect API key ID |
| `ASC_ISSUER_ID` | App Store Connect issuer ID |
| `ASC_KEY_P8` | API key `.p8` as base64 |

## Daily release

`Tools/prepare-release.py` finds the next version from the changelog, moves the entries under its heading and sets
`MARKETING_VERSION`. The release commit goes to `main` by a pull request and its tag is made only after its tests pass, a
run cancelled for lack of machines is started again. The job fails, and changes nothing, when a merged release has no tag
or when an app still has the update notes of the last version. `python3 Tools/test_prepare_release.py` tests the script.

## Versioning

Tags and releases are `major.minor.patch` without a prefix. `app-release.yml` compares the tag with the changelog
entries since the previous tag: only fixes (`### Fixed` or `### Security`, or an entry starting `Fixed:` or
`Security:`) raise the patch number, any other entry raises the minor number, and an entry starting `Breaking:` the
major number (the minor one before 1.0.0). 1.0.0 is a manual decision. Pushing a tag runs lint and tests and creates the GitHub Release; the tagged commit must be on `main`.
