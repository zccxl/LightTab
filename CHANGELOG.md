# Changelog

## 1.9.1 · Build 16

- Activate visible regular apps on the current Space directly and poll
  activation more frequently to make routine switching more responsive.
- Reuse a bounded cache of running app references, reduce redundant work
  in window scanning and history sorting, and build menu items, auxiliary
  windows and unused tile badges lazily.
- Run ↓ regular-window queries on a bounded concurrent queue and cancel
  superseded Accessibility reads between calls so a slow or hung app does
  not block expanding another app.
- Optimize release compilation, icon encoding and disk image compression,
  reducing the DMG from ~1.21 MiB to under 200 KiB while keeping all ten
  icon sizes up to 1024 × 1024.

## 1.9.0 · Build 15

- Press ↓ on an app to choose one of its regular windows in the same
  row. Press ↑ to return to the previous app selection. The numbered
  choices show size or state and support VoiceOver.
- Fetch details only on demand. Ignore late results after cancellation
  and skip app-level fallback when a specific regular window disappears.
- Recheck focus after switching to a regular window on another Space.
  Allow one recovery attempt when the destination is visible, the source
  app still has focus and no new input or selection has intervened.

## 1.8.0 · Build 14

- Show the direction and distance to full-screen windows on the same
  display. Both halves of Split View share a Space. Mark windows on
  other displays with a monitor and keep the dot for unknown locations.
- Distinguish hidden apps from groups of minimized windows. On compact
  icons, select the item to see its available location in the label.
- Expose selection, state and list position to VoiceOver and coalesce
  announcements during rapid navigation.

## 1.7.2 · Build 13

- Preserve rapid, separate Command-Tab gestures across late window scans
  and activation notifications. Discard superseded Dock and window actions.
- Keep recent-use order when a single window enters or leaves full screen.
  Ignore ambiguous toolbar windows when Space membership is unavailable.
- Reset pointer tracking after keyboard navigation.
- Coalesce canceled scans and reuse recent accessibility results while
  checking ambiguous windows in the background.
- Check permission scope on macOS 27.3 and verify shortcut delivery
  during setup.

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
