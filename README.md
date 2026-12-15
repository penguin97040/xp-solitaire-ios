# XP Solitaire for iPhone

A personal iPhone port of the Windows XP Klondike Solitaire game. The rules, scoring,
layout and card handling follow the original program. It runs fully offline, collects
no data and asks for no permissions.

## What is not in this repository

The card faces, card backs and app icon belong to the original game, so they are not
included. The build makes them from your own copies of two Windows XP files:

- `sol.exe`
- `cards.dll`

By default the build looks for both files in the folder that contains this repository.

## Building

You need a Mac with Xcode and Python 3.

```sh
# Make the card images and icon from your Windows files (once, or after changing them):
tools/build_assets.py --sol /path/to/sol.exe --cards /path/to/cards.dll

# Build an unsigned app package at dist/XP Solitaire.ipa:
tools/build_ipa.sh --sol /path/to/sol.exe --cards /path/to/cards.dll
```

You can also open `XPSolitaire.xcodeproj` in Xcode after running `tools/build_assets.py`.

## Installing on an iPhone

The `.ipa` is unsigned. A sideloading app such as AltStore or SideStore signs it with
your own Apple ID when it installs it. With a free Apple ID the app must be refreshed
every seven days, which AltStore can do automatically.

## Playing

- Tap the deck to draw. Tap the empty deck space to turn the waste pile back over.
- Drag cards to move them. Tap a face-down card at the bottom of a column to turn it over.
- Double-tap a card to send it to a foundation.
- Tap with two fingers to send every available card to the foundations, like the
  original right-click.
- The Game menu has Deal, Undo, Deck, Options and Move All to Foundations.
- The game in progress is kept if iOS closes the app in the background.

## Tests

```sh
xcrun swiftc -swift-version 5 -O XPSolitaire/Game.swift tests/main.swift -o build/game-tests
build/game-tests
```
