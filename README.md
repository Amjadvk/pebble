# Pebble

A softer cursor, in your own colour. A macOS app that replaces the arrow, link hand and text beam.

Made by Amjad.

## Build

```bash
./build.sh
```

This makes `Pebble.app` next to the script. It needs Xcode's command line tools, an Apple silicon Mac and macOS 26 or later.

## Release

1. Raise `CFBundleShortVersionString` in `Info.plist` and add a matching section to `CHANGELOG.md`.
2. Run `./build.sh`.
3. Quit Pebble. QStore's launch check looks for a running Pebble, so an open one makes it pass without testing the new build.
4. From the QStore folder, run `./bin/qstore ship path/to/Pebble.app`.

## How it works

macOS has no public way to change the system cursor, so `CursorEngine.swift` uses private window-server calls. A macOS update could break them. Pebble reads each cursor back after setting it, and saves Apple's originals in `~/Library/Application Support/Pebble` so it can restore them when it quits.
