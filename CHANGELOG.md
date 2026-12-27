# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), with versions numbered
`<major>.<minor>` and a two-digit minor (v1.00, v1.01 ... v1.10) to match the release folder names.

## [Unreleased]

## [1.05] - 2026-12-27

### Changed
- **Help** has a new look, like Download Queue Board's: buttons along the top for each topic (Getting started, Using machines and More), a big title for the page, headings in the app's colour, and lists with bullets and numbers so the steps are easier to follow. The wording is the same, just grouped into pages.

## [1.04] - 2026-12-26

### Changed
- Tidied the code: the few places where the app deliberately lets a small problem pass (for example when Windows has no light/dark setting to read) now say why. Nothing you see changes.
- Easier-to-see scrollbars in the light look: the scrollbar handle is darker, so it stands out clearly against the page. The dark look is unchanged.

## [1.03] - 2026-12-13

### Changed
- Choosing a folder now opens Windows' own Explorer-style folder window (Quick access, search, New folder and a Select Folder button) instead of the old "Browse For Folder" tree. It still opens on the folder already set, or the nearest one above it that still exists.

## [1.02] - 2026-12-07

### Fixed
- The taskbar and title bar icon is sharp and full size: Windows now gets every size of the icon, not just the small one.

## [1.01] - 2026-12-04

### Changed
- Help names Look again.

## [1.00] - 2026-12-01
First release.

### Added
- VirtualBox, VMware Workstation and Hyper-V machines in one list with state, system, memory, processors and snapshots, kept up to date.
- A tab for each program (and All, with a heading for each); show all or running only; find with Clear.
- Start (in a window or in the background), shut down, turn off, pause and resume, save state / suspend.
- Snapshots: list, take, go back to one.
- Open in the machine's own program, show its folder; extra folders of VMware machines (add and remove).
- Remembers the window's size and place; light and dark looks, Help and an About box.
