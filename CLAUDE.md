# unfold.apple

Unfold for Audiobookshelf. Design notes: claude.agent `proposals/2026-12-05-unfold.md`; slice plan:
claude.agent `proposals/2026-12-20-unfold-slice-1-plan-draft.md`. App ID `net.tomirish.unfold`,
CarPlay Audio on.

- Built to be published on the App Store: nothing specific to one network in the app; anyone signs
  in to their own Audiobookshelf server.
- One SwiftUI app: `UnfoldKit` (client, player rules, models) with iPhone, later Mac and Apple TV,
  screens on top. CarPlay is iPhone only, and it is how Unfold reaches Apple HomeView.
- Public repo: no secrets, server addresses, hostnames of a home, personal or family names in the
  tree, fixtures, simulator names or docs. Run `scripts/scan_secrets.sh` before every push; CI runs
  gitleaks over the whole history.

## Commands

- `swift test --package-path UnfoldKit`: the package tests (Swift Testing). Fast, no simulator.
- `scripts/test_app.sh`: `xcodegen generate`, then the app tests on a simulator. `SIMULATOR` (a
  name or UDID) picks one; `scripts/local.env` (gitignored) may set it on the Mac.
- `xcodegen generate`: `Unfold.xcodeproj` and `Unfold/Info.plist` are generated from
  `project.yml` and gitignored. Change `project.yml`, never the project.
- Fixtures: `scripts/make_test_audio.sh` and `scripts/record_fixtures.py` (README). The recorder
  refuses anything but 127.0.0.1 or localhost and scrubs tokens and paths;
  `FixtureHygieneTests` fails if a JWT, a home path or another IP gets in.

## Gotchas

- The audio streams from `/public/session/<id>/track/<index>`, which carries no token: never put a
  token in a URL. `index` is the server's track number (from 1), not the array position.
- Audiobookshelf rotates the refresh token on every refresh. `TokenKeeper` saves the new pair
  before retrying and runs one refresh at a time; a refused refresh signs out, a dropped
  connection never does.
- Time listened is wall time spent playing, not distance moved: a skip adds nothing.
- Simulators are named "Unfold Dark" (the Duo) and "Unfold Light" (iPhone 16 Pro) by default; any
  other names live in `scripts/local.env`, never in the tree.

## Departures from the repo standard and the iOS style guide

- **GitHub app CI.** The standard says a family app's test gate is `scripts/testflight.sh` on the
  Mac with no GitHub app CI. Unfold is public, so GitHub's Mac runners cost nothing: `test.yml`
  runs on every PR and on main, `secrets.yml` runs gitleaks. The TestFlight script will gate
  uploads as well.
- **Minimum iOS 26.0, not 27.1, for now.** GitHub's newest runner image has Xcode 26.6 (2026-12).
  When the runners have Xcode 27, move to iOS 27.1: `project.yml`, `UnfoldKit/Package.swift`
  (macOS 27 too), `test.yml`'s `DEVELOPER_DIR`, and drop this line (decided 2026-12-21).
- **The main screen's title is the library's name, not a greeting.** Apple's library apps title
  the screen with what it shows, and the title doubles as the library switcher.
- **The accent has two appearances:** plum `#6E2C7B` in light mode, coral `#FF8A5C` in dark, with
  `OnAccent` (white, or deep plum `#1B0A23` on coral) for text on a filled button, because white on
  coral fails contrast. A default until the owner chooses (plan, question 4).
