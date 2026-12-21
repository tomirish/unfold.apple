# Unfold for Audiobookshelf

A native Apple player for [Audiobookshelf](https://www.audiobookshelf.org/), the self-hosted
audiobook server: iPhone first (with CarPlay, which also brings it to Apple HomeView), then Mac
and Apple TV. Sign in to your own Audiobookshelf server and listen, with your place kept on the
server so every other app picks up where you stopped.

Unfold is an independent app for Audiobookshelf. It is not made by the Audiobookshelf project.

## What works today (slice 1)

- Sign in to any Audiobookshelf 2.26 or later with a username and password. https for servers on
  the internet; plain http only for names on your home network.
- Your library: Continue Listening, every book, search, and a library switcher when you have more
  than one.
- A book's page, and playing it from where you left off, with lock-screen and headphone controls
  and playback that keeps going with the phone locked.
- Your place saved to the server every 15 seconds of listening, on pause, and when you stop.
- On a foldable iPhone unfolded, the library and the book side by side.

Chapters, speed, sleep timer, bookmarks, downloads, CarPlay, stats and user management come in
later slices.

## Build and test

Needs Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
swift test --package-path UnfoldKit   # the client, player and models (runs on the Mac, no simulator)
scripts/test_app.sh                   # generates Unfold.xcodeproj and runs the app's tests on a simulator
xcodegen generate && open Unfold.xcodeproj
```

The tests never touch a real server. They read responses recorded from a throwaway local
Audiobookshelf seeded with generated tones:

```bash
scripts/make_test_audio.sh build/abs-books
# start Audiobookshelf from source on 127.0.0.1:13378, then:
python3 scripts/record_fixtures.py http://127.0.0.1:13378 "$PWD/build/abs-books"
```

## Layout

- `UnfoldKit/`: a Swift package with everything that isn't a screen (the Audiobookshelf client,
  sign-in and token refresh, the player's rules). The Mac and Apple TV apps will share it.
- `Unfold/`: the iPhone app (SwiftUI).
- `docs/icon/`: the icon's source drawings.

## License

MIT, see [LICENSE](LICENSE).
