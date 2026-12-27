# Changelog

## 1.7.1 · Build 12

- Read window properties directly from the macOS window list to reduce
  the time spent preparing the Command-Tab switcher.
- Reuse recently matched Dock items when switching between apps. LightTab
  checks the app path on each switch and looks up the item again if the
  cached reference is invalid or points to another app.

## 1.7.0 · Build 11

- The menu, full-screen labels, slider, permission guide and update window
  support English and Simplified Chinese. Follow macOS or switch in the menu.
- Check GitHub for stable releases manually, or opt into daily checks.
  Review notes, skip a version or defer its reminder for 24 hours.
  Downloads and installation remain manual.
- DMG packaging now generates an `update.json` release attachment for
  clients affected by GitHub API rate limits.

## 1.6.2 · Build 10

First open-source release under the [MIT license](LICENSE).

- Release builds exclude diagnostic commands and switcher debug logging.
  The packaging script removes compiler debug paths and checks the result.
- Fresh checkouts build with ad hoc signing. Local builds can select a
  signing identity explicitly.
- The source installer verifies a staged copy and can roll back a failed
  launch after an upgrade.
- The disk image includes English and Chinese instructions. The app bundle
  includes the MIT license and privacy notes. Each DMG has a SHA-256 checksum.
- Added a macOS workflow and window tests that run without Accessibility.

## 1.6.1

- Each full-screen window has its own switch target, badge and position in
  recent history. Regular windows of the same app stay grouped.
- Window queries run off the keyboard callback. A quick release can commit
  the selection while the snapshot is pending.

## 1.6.0

- Adjust the panel from 60% to 180% with a live preview. Reopen LightTab to
  access the menu when its menu bar icon is hidden.
