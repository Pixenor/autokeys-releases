# autokeys-releases
Release downloads and auto-updates for Pixenor AutoKeys

## Mac

`mac/` builds Pixenor Automate for macOS (Apple Silicon and Intel) with `.github/workflows/mac.yml`:
the app is the same `app.asar` as Windows (`mac/builds/<version>/app.asar.zip`) plus a small native
helper (`mac/helper/akhelper.swift`) that does the keyboard and mouse work AutoHotkey does on Windows.
Merging a new `mac/builds/<version>` to main publishes release `mac-v<version>`; `latest-mac.json`
tells the Mac app about it.
