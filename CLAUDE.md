# unfold.apple

Unfold for Audiobookshelf. Design: `docs/superpowers/specs/2026-12-21-unfold-design.md`. App ID `net.tomirish.unfold`,
CarPlay Audio on.

- Built to be published on the App Store: nothing specific to one network in the app; anyone signs
  in to their own Audiobookshelf server.
- One SwiftUI app: `UnfoldKit` (client, player rules, models) with iPhone and iPad, Mac and Apple TV
  screens on top. CarPlay is iPhone only, and it is how Unfold reaches Apple HomeView.
- Public repo: no secrets, server addresses, hostnames of a home, personal or family names in the
  tree, fixtures, simulator names or docs. Run `scripts/scan_secrets.sh` before every push; CI runs
  gitleaks over the whole history.

## Commands

- `swift test --package-path UnfoldKit`: the package tests (Swift Testing). Fast, no simulator.
  A test keeps settings in `MemoryDefaults()`: a suite of `UserDefaults` leaves a file on the Mac each time.
- `scripts/test_app.sh`: `xcodegen generate`, then the app tests on a simulator. `SIMULATOR` (a
  name or UDID) picks one; `scripts/local.env` (gitignored) may set it on the Mac. Every debug build
  in a simulator plays muted (`AVQueueAudioEngine`); `-sound YES` at launch lets it be heard. The rough run
  is a release build, and its made-up books are silence. A new or changed test that shows a page runs alone
  first, on the Duo and on the iPhone 16 Pro:
  `SIMULATOR="Unfold Dark" scripts/test_app.sh -only-testing:UnfoldTests/StatsPageTests`. Such a test compares
  the values behind the page. What only the page can show it reads with `expect(window, says:)`
  (`UnfoldTests/Screen.swift`), which waits for it; a fixed sleep is for an animation only. VoiceOver's list is
  empty in these tests.
- `scripts/rough_run.sh`: hours of rough use before a build goes out, and what counts as a fault
  (`docs/rough-run.md`). `package` needs no simulator; `simulator` uses the real app for minutes: run it
  after any change to the player's controls or its menu, whose slow presses only it tests.
- `scripts/test_all.sh`: the package's and the app's tests on a clean commit (`scripts/run_tests.sh`), the
  app's on `SIMULATORS` simulators at once: `SIMULATOR` and "<its name> 2" and so on, which `scripts/test_app_split.py`
  makes when they are not there and shuts down when it started them. It notes what passed.
- `scripts/test_changed.sh`: what an upload runs: the tests that the changes since the last commit that passed need
  (`~/.local/share/unfold/tested-commit`). `scripts/tests_for.txt` says which test files a source file needs. A new
  file gets a row there (`BuildScriptTests`), and `all` when many pages share it. `scripts/pick_tests.py pick BASE`
  only shows what would run. `scripts/test_all.sh` runs every test.
- `scripts/testflight.sh`: the TestFlight upload, from main's newest commit only. Needs
  `ASC_KEY_ITEM` in `scripts/local.env`.
- `scripts/check_profiles.sh`: whether the App Store profiles for the app and its widgets are on this
  Mac and allow what the entitlements ask for; the upload runs it first.
- A signed Mac build, for a Mac registered at Apple as a test device, uses the `Unfold Mac
  Development` profile (expires 2027-12-23); such a build does not update itself.
  `scripts/build_mac.sh` builds unsigned.
- `xcodegen generate`: `Unfold.xcodeproj` and `Unfold/Info.plist` are generated from
  `project.yml` and gitignored. Change `project.yml`, never the project.
- Fixtures: `scripts/make_test_audio.sh` and `scripts/record_fixtures.py` (README). The recorder
  refuses anything but 127.0.0.1 or localhost and scrubs tokens and paths;
  `FixtureHygieneTests` fails if a JWT, a home path or another IP gets in.

## Gotchas

- The audio streams from `/public/session/<id>/track/<index>`, which carries no token: never put a
  token in a URL. `index` is the server's track number (from 1), not the array position.
- Audiobookshelf rotates the refresh token on every refresh. `TokenKeeper` saves the new pair
  before retrying and runs one refresh at a time. The server answers 401 for its own errors too, so
  a refused refresh is tried once more and then only asks the person to sign in again: nothing but
  Sign Out or a new sign-in removes the credentials.
- `AppModel.start()` runs once, for every window and the car: a second player would stop the book.
- Exact times (`AVURLAssetPreferPreciseDurationAndTimingKey`) are for files on the device only: on
  a stream they fetch the whole file before the first sound (72 MB of 72 MB, measured 2026-12-22).
  Nor for an MP3 smaller than its first frame says: the player goes on in silence to that length.
- Voice Boost's tap names its track. A tap on the mix of all tracks (no track named) comes after the
  volume: it would work against the sleep timer's fade (measured 2026-12-25). `VoiceBoost.process` and the
  tap's callbacks run on the audio thread: no allocation, lock or object there.
- Redirects are followed only for a GET on the same scheme, host and port (`URLSessionTransport`).
- App Store Connect refuses an upload that calls a "required reason" API missing from
  `Unfold/PrivacyInfo.xcprivacy` (UserDefaults, `systemUptime` and disk
  space are declared): add a new one there.
- The widgets' buttons are `AudioPlaybackIntent`s, which the system runs in the app, launched with no
  window if need be. `PlaybackIntents.swift` is in both targets; `WidgetActions` is each target's own.
  `WidgetBridge` writes the file they read. A field added there leaves the app: a test lists them.
- Taking Finished off a book makes the server set its place to 0 and ignore a place in the same call
  (v3.0.0). `OfflinePlayback.unfinish` holds the place and sends it after the mark.
- `Player.move(to:because:)` is the one way the place moves other than by playing on: the history and
  the sleep timer hang on it.
- The sleep timer at night (`NightHours`, `Player.startSleepAtNight`): `setSleep(.off)` is the listener turning
  it off, which holds until the next From; anything else that ends a timer sets `sleep = .off`. CarPlay
  is known by its screen or its sound (`AppModel.carSigns`), and no timer starts by itself there.
- Time listened is wall time spent playing, not distance moved: a skip adds nothing.
- Nothing in `MainView` or the pages may read `player.elapsed` or `CurrentBook`: each second would draw
  all the tabs again. `TabsTests` counts it (`Redraws`). `LeftText` is a view of its own for that.
- `NowPlayingView` is the only player: over everything, or with `isListAway` as a part of the wide Library. There it
  sets its dark colours itself, as `preferredColorScheme` would reach the list beside it.
- Skip lengths come from `player.settings` (`SkipButton`), never a number in a view.
- What an audiobook's PDF is called on the server is never a path here (`BookFile.fileName`), and nothing about a PDF may
  fail or hold up the audio: `DownloadsModel` keeps the two apart by `BookFile.isOne`.
- A PDF opens through `Navigation.open`, never from a view of its own: what a phone unfolds takes such a view away.
- What the Lock Screen and the car show is made in one place, `NowPlayingCard`.
- The colors to pick from are one table, `AppColor.shades` in `UnfoldKit`. After changing one run
  `scripts/make_icons.py`; the default's are in `AccentColor` too (tests compare both). In a view use
  `.tint`, or `\.accent` where a `Color` is needed: `Color.accentColor` never follows the pick. With no color
  picked `.tint` is the window's, in the window's mode: a part with a `colorScheme` of its own sets `.tint` itself.
- The player's slider covers the chapter (`Player.chapterSpan`, `Player.slide`); how far the whole book is stands
  in words under the chapter's name, in every window (`DurationText.heardAndLeft`, as in the small bar and the car). Far moves go through the chapter list.
- On a folded Duo only Close goes in the player's bar: the system puts that at the side, and anything else in a
  row above the cover. The night timer's notice lies over the cover there.
- iOS leaves the keyboard out of screenshots while a password field has the focus: a Sign In picture
  without a keyboard may still have one up.
- The system offers to save a password that is still in its field when the form goes away. Forget it
  after that (`SignInModel.forgetPassword`), not before.
- The scripts take the newest iPhone simulator unless `SIMULATOR` or `scripts/local.env` names one;
  personal simulator names stay out of the tree.

## Departures from the repo standard and the iOS style guide

- **GitHub app CI.** The standard says a family app's test gate is `scripts/testflight.sh` on the
  Mac with no GitHub app CI. `test.yml`
  runs by hand only (`gh workflow run test.yml`) until Unfold is in the App Store: don't start it while building
  (Tom, 2026-12-26). `secrets.yml` runs gitleaks on every push to main and every PR. `scripts/testflight.sh`
  uploads nothing that has not passed the tests its changes need (`scripts/test_changed.sh`).
- **Minimum iOS 26.0, not 27.1, for now.** GitHub's newest runner image has Xcode 26.6 (2026-12).
  When the runners have Xcode 27, move to iOS 27.1: `project.yml`, `UnfoldKit/Package.swift`
  (macOS 27 too), `test.yml`'s `DEVELOPER_DIR`, and drop this line (decided 2026-12-21).
- **The Library tab is titled with the library's name, not a greeting.** Apple's
  library apps title a screen with what it shows, and the name doubles as the library switcher.
- **The accent has two appearances:** deep blue `#0E779D` in light mode, orange `#FF6D10` in dark, with
  `OnAccent` (white, or near black `#121213` on orange) for text on a filled button, because white on
  orange fails contrast (light mode blue since 2026-12-23; the iOS style guide has it too). That is the
  default: the listener can pick another on iPhone and iPad.
- **Stats is an open book in every range,** the bars standing on its pages, not a large total with a chart under
  it: that is Unfold's own. The book opens once each time the page comes up, and then the bars play their sound
  wave (`SoundWave`), never both at once; another range plays the wave alone. Neither with Reduce Motion or
  VoiceOver. Where bars, months and days lie is `StatsBook` and `YearBook` in UnfoldKit, and every range is added
  up from the same days (`RangeTotal`).
- **A finger that goes sideways over the book turns its page** (`PageSwipe`), and only that: up and down stays the
  page's scrolling. Going back in time turns a page and plays no wave. A finger held first (0.3 s) reads the
  bars instead.
- **The server knows no pauses in a session,** and it files one under the day it began by its own clock. So a day's
  books say when they stopped only where nearly all in between was listening (`Sitting`), and name the weekday
  where the server's day is another one here.
- **`BookPlace` is measured in hundredths of a point.** Unrounded, the page is laid out for its own width plus a
  rounding error, measures that, and never comes to rest: the app froze on an open Duo.
- **A width that is measured and then drawn with is measured on something its content can't widen**
  (`minWidth: 0`), or a page that gets narrower stays as wide as it was. A page has a test that turns it, not
  only one for each shape.
