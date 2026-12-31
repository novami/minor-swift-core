# Changelog

## Unreleased

## 0.4.0

- MinorUI has `MinorTabs`, tabs of a settings window in one frame. The selected one has the accent color.
- Fixed: the reason of a failed update in the Updates section goes through `reason` of the labels, so apps can show it in their language.

## 0.3.1

- Fixed: buttons of the window about an update have the accent color, they were gray while the window did not have the keyboard.

## 0.3.0

- Breaking: MinorUpdater never restarts the app by itself. A found update is downloaded and verified in the background and installed when the
  app quits. The app offers it with `waiting`, `showsReminder` and `restartAndUpdate()`. `canInstallNow` is replaced by `confirmRestart`,
  `installUpdate()` by `restartAndUpdate()` and the text `postponed` by `ready`.
- A download that was not installed, for example after a crash, is used again instead of downloading it once more.
- Fixed: cancelling the quit during an update no longer opens the app again after a later quit.

## 0.2.3

- Fixed: after an update the app opens its windows and works at once. What is new shows in a window of its own that nothing waits for,
  and that does not take the keyboard.

## 0.2.2

- Security: MinorUpdater checks the signature and the version again on the copy made with administrator rights, right
  before it replaces the app. The copy belongs to root, so it cannot be changed after the check.
- Fixed: MinorUpdater puts the old app back when the replacement with administrator rights fails.
- Fixed: MinorUpdater no longer blocks the app while it copies the update or waits for the administrator password.

## 0.2.1

- Fixed: MinorUpdater no longer hangs while quitting for an update when the app replies to `applicationShouldTerminate`
  later from the main actor.

## 0.2.0

- MinorUpdater: the notice after an update can list what is new as bullets in a twice as wide window
  (`UpdateNoticeLabels.installedNotes`).
- app-release stops a release whose version does not match its changelog (patch for fixes only, minor otherwise),
  and takes the release notes also from a `## [X.Y.Z]` section.

## 0.1.19

- MinorUpdater: an app in a read-only folder (e.g. /Applications on a managed Mac) updates into ~/Applications and only if that fails asks for the administrator password. Settings show the found version instead of nothing, and the install no longer opens the browser.
- app-test also builds Release, so a Release only compile error fails before a release tag is pushed.

## 0.1.18

- MinorUpdater: the user is told after a restart that the app was updated, and once per version that an automatic install failed (`presentNotices(labels:)`, `onNotice`).

## 0.1.17

- MinorUpdater: a check and the automatic install no longer open the release page when the app cannot replace itself. Only `installUpdate()` does.

## 0.1.16

- MinorUI: one standard for lists. `MinorMetrics.list` (12 pt, 20 px rows) replaces `fileTree` and `objectTree`, new `twoLineList`, `detailFont`, `indentation`, `iconSize` and `List.codeFont`. `apply(to:)` also sets the indentation of an outline.

## 0.1.15

- MinorUpdater: the automatic check runs every hour instead of every 24 hours (`checkInterval`).

## 0.1.14

- MinorUpdater: the download uses a download task (fast, instead of byte by byte), follows redirects only to GitHub over HTTPS and must match the announced size exactly.

## 0.1.13

- MinorUpdater: a release asset without a SHA-256 digest is refused (`UpdateError.digestMissing`) and a download larger than the announced size is stopped.

## 0.1.12

- MinorUpdater: `lastCheck` is the time of the last check even when it failed, `lastCheckFailure` holds the reason and survives a restart. `UpdatesSection` shows it in red, `Labels` gains `checkFailed`. A failed check is retried hourly as before.

## 0.1.11

- New product MinorUI: `MinorMetrics` (font size, row height and spacing of file trees, object trees and data grids) and `MinorStyle` (divider and grid line colors, result icon), so the Minor apps look alike.

## 0.1.10

- MinorUpdater: an app that runs translocated (a read-only copy made by macOS because of the quarantine mark) gets the state `translocated` instead of an error. `UpdatesSection` offers a button that removes the quarantine mark from the app in its real place and reopens it, `Updater.removeQuarantineAndRestart()` does the same. `Labels` gains `translocated` and `removeQuarantine`.
- lint runs on Linux. app-test skips pull requests from the same repository, they are tested locally and on `main` after the merge.
- app-release publishes only when `test / xctest` of the tagged commit passed. The caller job must grant `checks: read`.

## 0.1.9

- MinorUpdater: `Updater.State.downloading` carries the progress fraction, new states `installing` and `restartNeeded`. `UpdatesSection` shows the percentage and the install step, `Labels` gains `downloading`, `installing` and `restartNeeded`.

## 0.1.8

- MinorUpdater: `UpdatesSection`, one shared settings section (automatic updates switch, current version, last check, check-and-install button). `Updater` gains `automaticUpdates`, `lastCheck` and `checkAndInstall()`.

## 0.1.7

- MinorUpdater installs a found update automatically (`automaticInstall`, on by default, needs `automaticChecks`). The app restarts. `canInstallNow` lets the app postpone it.
- MinorUpdater no longer opens the release page when the app runs translocated (a quarantined app not moved by Finder). It reports how to fix it instead, because installing is impossible from that read-only copy.

## 0.1.6

- MinorUpdater installs only an asset served over HTTPS from `releases/download` of the configured repository on github.com; the checksum comparison ignores case; the unpacked download is deleted when verification fails.

## 0.1.5

- app-test and app-release trust the package build plugins listed in the app's `.github/trusted-package-plugins.json` (exact commits).

## 0.1.4

- app-test and app-release take optional `cache-path` and `cache-key-files` inputs to cache a script-built product (e.g. a bundled ffmpeg); saved only from the default branch (release only restores).

## 0.1.3

- Reverted the DerivedData cache in app-test (no measurable speedup on runners).

## 0.1.2

- app-test workflow caches DerivedData (saved only from the default branch).

## 0.1.1

- Fixed release workflow (runner context in job env).

## 0.1.0

- MinorLog: unified `os.Logger` per subsystem, diagnostics export.
- MinorKeychain: generic-password storage.
- MinorUpdater: GitHub Releases updater with Developer ID signature verification.
- Reusable workflows: lint, app-test, app-release.
