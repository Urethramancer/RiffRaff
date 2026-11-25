# Riff-Raff

A fast, keyboard-first macOS launcher inspired by Alfred, built in Swift and SwiftUI.

## Features

- **Global Hotkey (`⌥ Space`)** — Summon Riff-Raff from anywhere (customisable in Settings).
- **Application & Alias Search** — Fuzzy-matches installed apps across standard and custom folders (such as Unity editors), including bundle aliases (`vsc` / `vscode` → Visual Studio Code) and usage-frequency ranking.
- **Steam Library Discovery** — Automatically reads Steam `libraryfolders.vdf` and `appmanifest_*.acf` manifests so installed Steam games launch directly via `steam://rungameid/…`.
- **Path Exclusions (`⌘.`)** — Hides noisy paths such as Xcode `DerivedData` and `Build/Products` debug builds by default; press `⌘.` inside the launcher to toggle visibility when needed.
- **LaunchServices Micro-Sidebar (`Tab` / `⌘1`–`⌘9`)** — Inspect alternative openers (`Open With`), Quick Look (`⌘Y`), Reveal in Finder (`⌘R`), Copy Path (`⌘C`), Move to Trash, and Open in Terminal (`⌘T`).
- **Running App & Command Tracking** — Shows a running indicator on active apps with **Quit**, **Hide**, and **Force Quit** actions, plus **Stop Command** for active Riff-Raff shell jobs.
- **Path Browsing & Live Directory Summaries** — Type `/`, `~`, or `./` to browse directories with `Tab` completion, `⌘↑` parent navigation, and live `UTType` media/file breakdowns.
- **Persistent Clipboard History (`cb`)** — Saves recent text copies to Application Support while skipping concealed/transient password-manager entries.
- **Directory Commands & Multi-Step Workflows** — Run marker-based project commands (`go.mod`, `Package.swift`, `fiat`, `.git`, etc.) or chain shell, app, URL, and clipboard steps in Settings → **Workflows**.
- **Keyword Shortcuts & Inline Calculator** — Configurable web/shell/app keywords (`g`, `d`, `gh`, `sh`), built-in system utilities, and an inline arithmetic evaluator (`24 * 17`, `= sqrt(81) + 1`).

## Building

Build a Release `.app` bundle using Git tags for the marketing version and commit count for the build number:

```bash
./build.sh
```

Run the unit test suite:

```bash
xcodebuild -project RiffRaff.xcodeproj -scheme RiffRaff -configuration Debug test
```

## Configuration

Configuration is stored in `~/Library/Application Support/RiffRaff/config.json` and can be edited via **Settings (`⌘,`)** across **General**, **Search**, **Keywords**, **Commands**, and **Workflows**.
