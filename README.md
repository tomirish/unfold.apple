# AudioLibrary for Audiobookshelf

A native Apple player for [Audiobookshelf](https://www.audiobookshelf.org/), the self-hosted
audiobook server: iPhone first (with CarPlay, which also brings it to Apple HomeView), then Mac
and Apple TV. Sign in to your own Audiobookshelf server and listen, with your place kept on the
server so every other app picks up where you stopped.

AudioLibrary is an independent app for Audiobookshelf. It is not made by the Audiobookshelf project.
Until 2026-12-31 it was called Unfold, and the code still uses that name.

## Slice 1: your library and your place

- Sign in to any Audiobookshelf 2.26 or later with a username and password, over https only (the
  home network too).
- Your library: the books in progress, every book, search, and a library switcher when you have more
  than one.
- A book's page, and playing it from where you left off, with lock-screen and headphone controls
  and playback that keeps going with the phone locked.
- Your place saved to the server every 15 seconds of listening, on pause, and when you stop.
- On a foldable iPhone unfolded, the library and the book side by side.

## Slice 2: listening controls and the foldable layout

- Chapters: the one playing, previous and next, and a list that jumps.
- Speed from 0.8x to 3x, kept per book on the phone. Time left is shown at that speed.
- Voice Boost, in the speed menu: quiet narrators louder and clearer, loud parts held. Off until
  turned on, and kept per book as the speed is; the next book of a series takes it over. Turned on or
  off while a book plays, it is silent for up to half a second and goes on where it was. On iPhone, iPad
  and Mac.
- A sleep timer (5 to 60 minutes, or the end of the chapter) that counts only while playing. The last
  30 seconds get softer. A shake in the last two minutes, also with the phone locked, brings the sound
  back and adds five minutes. The next Play goes back 30 seconds. On iPhone and iPad it also takes a time of
  your own, up to 12 hours, or the end of one of the next two chapters, and Add 5 Minutes gives a running one more.
- Auto Sleep Timer, under Sleep Timer in Settings (off at first): the timer starts by itself when a book plays
  between two times, 10 PM and 6 AM at first. It stops the book after 5 to 60 minutes or with the chapter. The
  player says so for eight seconds. Turned off, it stays off until the next night. A timer you set is never
  replaced. It does not start with CarPlay; a car with only Bluetooth looks like a speaker, and there it
  does. On iPhone and iPad.
- Bookmarks, under More in the player: add at the current place, rename, delete, jump.
- Library filter (in progress, not started, finished) and sort (title, author, recently added, length).
- The Library by book, series, author, narrator and list, each as a list or as covers; one search over all of it.
  A book's row names its narrator too. "(Unabridged)" at the end of a title is left out.
- The player: a cover as large as fits, title and series, the chapter's slider with how far the book is, and one
  strip of buttons: Speed, Sleep, Chapters, Up Next and AirPlay, which is in the accent color while the sound
  goes to another output. The author is in Book Details.
- Unfolded and held wide: Now Playing fills the screen, cover on the left; Details, Chapters and Bookmarks open
  on the right with the player beside them, and the list left open is there again the next time.
- Unfolded and held upright, or on an upright iPad: a list takes the cover's place, with the buttons below
  it. Details opens as a sheet.

## Slice 3: downloads and listening offline

- Download a book from its page: it keeps coming with the phone locked or AudioLibrary closed, and the
  cover comes with it. Cancel, or remove a download. A file that fails is asked for again by
  itself; the files already here stay, and Try Again fetches only the rest.
- A downloaded book plays from the phone. With a connection the server still gets a normal
  session, so progress syncs as usual.
- With no connection, the library shows what is downloaded and those books play. Listening done
  offline is kept on the phone and sent when AudioLibrary next has a connection.
- A Downloaded filter in the library.
- The PDFs that come with a book are downloaded with it.
- Downloads belong to one account on one server: signing in as someone else clears them.

## What comes with a book

- A PDF beside the audio, with maps or tables, has a row on the book's page: Comes with this book. Several have a
  row each. In the player it is Open the PDF, under More; on the Mac a button in the player bar.
- It opens over the whole screen while the book plays on, with a small player at its foot: two pages beside each
  other on an unfolded phone held wide, one below the other elsewhere. Zoom, Search and Share. It opens at the page you left, which is
  kept on the device. On the Mac it has a window of its own.
- Downloaded with its book, it needs no connection. A book downloaded before gets its PDF the next time there is
  one. A PDF that can't be fetched never holds up the book.
- An item with a PDF and no audio is read: its button is Read, it shows no length and stays out of Up Next and the car,
  Download keeps the PDF on the device, and it is finished only when you mark it.
- An ebook has the same row. An EPUB opens in AudioLibrary, over the whole screen while the audiobook plays on: swipe, tap an edge or
  press an arrow key to turn the page, and two pages stand beside each other where the window is wide. aA has the size of the text, its font and
  the color of the pages, for all ebooks. Chapters, Search and Share are beside it. It opens at the spot you left, which is kept on the
  device. A link in the book has a way back.
- An ebook runs no scripts of its own here and fetches nothing from the internet.
- An EPUB that is copy-protected or has pages of a fixed size says so, and can be shared. MOBI, AZW3, CBR and CBZ
  go to other apps, such as Apple Books, by a tap on the row.
- Not in the car, nor on Apple TV.

## Slice 4: CarPlay

- Three tabs in the car: Continue, the book you're in with Up Next below it; New, the books added last; and
  Library, a tile for all books and for each list you have turned on in the app.
- Choosing a book plays it and opens the system Now Playing screen, with a speed button that steps
  through 1x to 2x. Chapters skip with the car's next and previous buttons.
- With no connection, Library is your downloaded books, New has only those, and Up Next says which books need one. Apple HomeView shows AudioLibrary the same way.
- The CarPlay audio entitlement is in `Unfold/Unfold.entitlements`; a signed build needs it on the
  App ID's provisioning profile.

## Widgets

- Home Screen, small and medium: the book you're on, time left at its speed, and Play or
  Pause without opening AudioLibrary. The card takes the cover's colour, and the button the color picked under
  Appearance.
- The large one has the next three books of Up Next below, or as many as fit. A tap on one shows it in AudioLibrary.
- Lock Screen: how much of the book was heard, and the title with time left. StandBy too.
- The app leaves the widgets one small file, up to four covers and the picked color in an App Group. They
  never sign in or use the network, and Sign Out empties the file.

## Slice 5: Profile and the admin tools

- Profile, a tab of its own: your photo and name, the hours and days you listened, and every book you marked finished,
  counted. Under them Recent Books, the ones you listened to last, in the strip of a series' page. Show All has every
  finished book with its day.
- Listening Stats, a page on top of Profile: a week, a month, a year or all time as bars, with what was more or less than
  before. An arrow or a swipe goes back in time, and a finger held on the bars reads them.
- A week and a month show their books, each with its time in them. A tap on one shows all the days that book was
  heard, however long ago, and a tap on its name opens it. A tap on a day's bar shows the books of that day.
- A year stands in its months and all time in its years: a tap on a bar goes there. Both have a few facts: the longest series and book, the biggest day and the most days in a row. One that would say
  little is left out. Those of a year are of what you heard, and those of all time of every book you marked finished.
- It is your server's record, from every device and app.
- A tap on the photo chooses one in Apple's picker, so AudioLibrary sees that photo and no other. A small
  copy without place or camera data stays in the app's own folder, for this account and on this device
  alone. It is never sent anywhere, and Sign Out removes it.
- Users, for admins, under Server in Settings: who listened last and to what, with who is listening now on top (heard on the
  server in the last two minutes). A tap shows how many books somebody finished and has in progress, the hours they
  listened, and their books, the latest first. None of it is kept on the device.
- Add an account there with a type and download permission. The pencil on somebody's page switches their account off or on,
  changes its type or download permission, resets its password, or deletes it after a confirmation. Root can only be changed by root and is
  never deleted, and nobody deletes or switches off their own account.

## Duo polish

- Now Playing opens full screen from the mini player with a zoom, and takes its background from
  the cover's colour, darkened so white text stays easy to read.
- The cover sizes to the screen, folded or unfolded, and the play button grows with Dynamic Type.
- Folding, unfolding or turning keeps the open panel: beside the player, in the cover's place or as a sheet.
  Layout changes animate, except with Reduce Motion on.
- Unfolded, the Library has the player in its right half, until a book is chosen. Hide List gives the same player
  the whole screen. Nothing loaded yet, it shows the book heard last, and only Play loads it.

## The tabs

- Library and Profile, where the system puts them: along the bottom of a phone
  and of an unfolded one held upright, down the side of a folded one and of an unfolded one held
  wide, along the top on iPad.
- Library is one page and the first thing AudioLibrary shows. On top the book in progress, with a wide button that
  plays and pauses it there; with several, one card each, a swipe apart, the latest heard first. Then the
  search, a box for each list with how many are in it, and all books. The lists are Series, Authors, Ebooks (the
  books that come with a PDF or an ebook), New (the books added last), Up Next and Downloads, and Narrators,
  Lists and Bookmarks for whoever turns them on.
- Scrolled down, search and boxes become one line that stays on top. A box and its word in the line do the same:
  the page shows that list. Books goes back to the books.
- The buttons beside All Books show them as a list or as covers, filter them and sort them. The one at the top right
  is Customize Lists: which lists have a box and a word, and in which order. Kept on the device. Holding a box can hide it too.
- Unfolded, the player is beside the list in place of the cards, and the other books in progress are small tiles
  above all books: Also Started.
- With nothing in progress there is Discover in place of the card: books of nothing begun yet, new ones each day.
- With no connection and no library loaded, the page shows what is on the device, with the downloaded book heard last to
  go on with. Only the sign on top says Offline.
- A round play button starts and pauses its book where it is. The large button on a book's page opens the player.
- The sign on top of the page says when your server hasn't got everything you heard: Syncing, Offline, Waiting or
  Not Synced. A tap tries again, and shows why, the books and the last sync. What waits is sent by itself, every three minutes
  while AudioLibrary is open.
- A tapped book is pushed where there is room for one page, as on an unfolded phone held upright, and opens beside the page on one held wide
  and on an iPad, lying or upright.
- On a wide screen the list of the Library, beside the player and every page opened from it, and the rows of Settings
  can be put away with Hide List. The page beside them takes the whole width, and Show List brings them back where they were. Kept
  until it is changed, once for the Library and once for Settings. With the Library's list away, Back from a
  book goes to the player.
- A series' page: its covers as one folded strip that opens at the current book and slides, from edge to
  edge of the screen. The cover it stops on unfolds, a tap on a folded cover unfolds that one, and a tap
  on the open cover goes to the book. A line with a piece for each book, as long as the book is, marks the
  open one, slides the strip with a tap or a drag, and says how much was listened to and is left. One
  line names the next book and plays it, and stays with it while the strip slides. Download the Rest is for the
  books still to be heard; it says the size and asks first.
- The series under a book's title, in the player and on the book's page, opens that page; so does
  View Series under More in the player.
- The current book sits in a small bar with the tabs: how far it is, the time left, the skip back,
  Play and Pause. Tap it for Now Playing. It stays away while the same book's card,
  or the player, is on the screen. Before anything plays it is the book heard last, and a tap
  shows its page: only Play starts the sound.
- There is one player on a wide screen. In the Library the bar's tap brings it back beside the list; from Profile
  and Settings it opens over them, and closing it leaves them as they were.

## Settings

- They are the third tab. A row for each page: Playback, Sleep Timer, Downloads and
  Appearance, then Server and About.
- Server has its address, its version and your name on it, whether your server has everything you heard, Users for admins, and Sign Out.
  Its row says it too, and Profile does as soon as something waits or was refused.
- About has the version of the app.
- Each page fits a folded Duo without scrolling. What a setting does stands under it.
- On a wide screen the rows stay on the left, with the open page on the right.

## Appearance

- A color for the buttons, bars and rows: AudioLibrary's own (orange in dark mode, blue in light), six others, or
  Your Own, any color from Apple's color picker. The page shows it in both modes.
- Each has a shade for dark mode and one for light, at least 4.5 to 1 against the pages and cards. Your Own
  keeps its hue, and is made lighter or darker only as far as that takes.
- The app icon in six colors, on iPhone and iPad. It is a pick of its own, because iOS shows a note each
  time the icon changes.
- Words Under the Player's Buttons: on at first. Off, the strip shows its symbols alone and the cover is larger.
  At the largest text sizes the words stay.
- Kept on this device, also after Sign Out. The Apple TV app keeps AudioLibrary's own color.

## Playback settings

- Skip Back and Skip Forward: 5, 10, 15, 30, 45 or 60 seconds, 15 and 30 at first. The same in the
  player, the small bar, on the Lock Screen, in the car and with the keys.
- Speed for New Books: only for books never started. One under way keeps its own.
- Rewind When You Come Back: after 10 seconds away Play goes back 5 seconds, after 5 minutes 10,
  after an hour 20, after a day 30. Once per stop, and never where you or another device chose the place.
- Lock the Progress Bar: it only shows, in the player, on the Lock Screen and in the car.
- Under Sleep Timer: Shake for 5 More Minutes, Auto Sleep Timer, and Rewind After Sleep: off, or 10 seconds to 5 minutes. After
  sleep the longer of the two rewinds counts, never both.

## Up Next and Downloads

- Up Next, a button in the player and a list in the Library: your own picks, to drag and to swipe off, then the
  rest of the series. At the end of a book the first of them starts, unless the sleep timer is set to the
  end of a chapter. Add to Up Next is on a book's page; or hold a cover or a row.
- Its setting is there too: Continue the Series.
- Downloads, a list in the Library: by series in its order, with what is coming, paused, failed or waiting, and why it
  waits. Remove one by a swipe, or a whole series at its name.
- Downloads under Settings has what comes by itself, Download Ahead (off, 1, 2, 3, 5 or all; 2 at first), Use Cellular
  Data (off at first) and Remove When Finished (on at first), and the room taken and left.

## More, in the player

- Playback History: each jump in this book, each sleep, and each time another device's place was taken,
  for 30 days and on this device alone. Tap a line to go back there.
- Mark as Finished asks first and stops the book. Undo shows for a few seconds and brings the place back.
  Any other book is marked on its page, or by holding its cover, with no question. Mark as Not Finished is in
  the same places, and puts the book at its beginning.
- Remove from Continue Listening keeps the place. The book returns when it is played again.
- Add Bookmark and Bookmarks, Book Details, and Download.

## The Lock Screen, Control Center and the car

- The bar follows the chapter, as in the player. The first line is the chapter, the second is about
  the whole book: `35% · 10 h 55 min left`. The car has the book's title below.
- A book without chapters has its title first, and the bar covers all of it.

## iPad

- The same app runs on iPad in every orientation and in Split View and Slide Over, with the
  unfolded Duo layouts at regular width.
- A Controls menu with keys: Space plays or pauses, Command-Left and Command-Right skip back and
  forward, and adding Shift moves by chapter.
- The app tests run on an iPad simulator as well as an iPhone (`DEVICE=iPad`, below).

## Mac

- A native Mac app on the same code, with the iPad's own pages in a window of the Mac's: in the sidebar
  All Books and every list (Series, Authors, Narrators, Lists, Up Next, Downloads, Bookmarks, New, Ebooks)
  with how many there are, then Profile. The order and the hidden lists of an iPhone stay on
  that iPhone: here all of them show, in this order.
- Above All Books is what you are hearing, a card for each book in progress with Resume on it, and Discover when nothing
  is begun. In Progress under Filter and Sort has them one below the other.
- A book's page has the cover at the left and the words at the right.
- All Books starts as covers, with who wrote each and what is left of it. Point at a cover to play it; a right click
  has what holding it has on the iPhone. What is opened from a page lies on top of it, with Back.
- In the toolbar: list or covers, Filter and Sort, Refresh, and a search over books, series, authors and narrators.
  With more than one library on the server its name there is the way to the others.
- A player bar along the bottom: the chapter with its own slider, speed, the sleep timer with a time of your own,
  Chapters, Up Next, AirPlay, and More with Mark as Finished, Add Bookmark, View Series, the details, bookmarks and
  history.
- A click on the cover in the bar opens the full player over the whole window: a large cover, and a list beside it,
  the chapters at first. Escape or the arrow at the top closes it.
- A mini player, from the last button in the bar or Shift-Command-M (Mini Player in the Window menu): the cover, the book and
  its chapter, back, play and forward, and the chapter's slider, in a small window that stays over those of other apps and
  opens where it was left. It takes the place of the big window, and its arrows bring that back with the page it showed. Escape,
  Command-W or the button that shows when you point at it closes it; a click on the app in the Dock opens the big window then.
- Settings, Command-comma, in a window of their own: Playback, Sleep Timer, Downloads, Appearance, and Server with its
  version, what still waits to be sent, Users for admins, and Sign Out, which asks first. They are the iPhone's pages,
  without what a Mac has not: shaking, cellular data and the other app icons.
- The Controls menu has the same keys as the iPad, and Add Bookmark (Command-D), the sleep timer and the speed. The Go menu
  has All Books, Series, Authors, Up Next, Downloads and Profile on Command-1 to 6, and Now Playing on Option-Command-P.
  Command-F goes to the search.
- Comes through TestFlight with the iPhone and iPad app, as the same version.
- Sandboxed, with outgoing network only. Downloads and offline listening work as on the phone.

## Apple TV

- Sign in with the remote, Continue Listening and the library as shelves of covers, and a Now
  Playing screen in the cover's colour. The remote's Play/Pause button plays and pauses.
- Apple TV streams only; it keeps no downloads.
- Comes through TestFlight with the others, as the same version. Its icon has three layers that move apart when it is
  focused.

## The look

- The fold moment: unfold with Now Playing open and the cover glides to the left half while the
  controls slide in beside it; fold and they come back. A spring, off with Reduce Motion.
- Haptics for play and pause, a new chapter, a saved bookmark, a finished or failed download, the
  server found and a refused sign-in.
- Loading, empty and error states in plain words, with Try Again where it helps.

## Build and test

Needs Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
swift test --package-path UnfoldKit   # the client, player and models (runs on the Mac, no simulator)
scripts/test_app.sh                   # generates Unfold.xcodeproj and runs the app's tests on a simulator
DEVICE=iPad scripts/test_app.sh       # the same on an iPad simulator
SIMULATORS=2 scripts/test_app.sh      # the same, split over two simulators at once
scripts/test_all.sh                   # the package's and the app's tests, on a clean commit
scripts/test_changed.sh               # only those that the changes since the last commit that passed need
scripts/rough_run.sh                  # hours of rough use, to find crashes, freezes and lost places (docs/rough-run.md)
scripts/build_mac.sh                  # builds the Mac app
scripts/build_tv.sh                   # builds the Apple TV app
xcodegen generate && open Unfold.xcodeproj
```

GitHub runs no tests by itself: `test.yml` runs the package's and the app's tests, on an iPhone and an iPad simulator, and
builds the Mac and Apple TV apps, only when it is started by hand. What every push and pull request gets there is a
search for secrets. The tests that count run on the Mac, before each upload.

`scripts/testflight.sh` tests, then builds the app for iPhone and iPad, Mac and Apple TV from the same commit
with the same build number, and uploads all three to TestFlight. Nothing is uploaded until all three are
signed and Apple's validation accepts them. It needs a clean checkout of main's newest commit, an app record
at App Store Connect with iOS, macOS and tvOS, and `ASC_KEY_ITEM` in `scripts/local.env` (the script's header
says what that is). On the Mac it needs:

- the team's Apple Distribution certificate, and its Mac Installer Distribution certificate (the keychain
  calls it 3rd Party Mac Developer Installer);
- the `Unfold App Store`, `Unfold Widgets App Store`, `Unfold Mac App Store` and `Unfold TV App Store`
  profiles. `scripts/check_profiles.sh` says what is missing.

Each successful upload writes its time to `~/.local/share/unfold/testflight-last-upload`.

`PracticeServerTests` and `PracticeServerAppTests` write to a real practice server, and only when its
address and passwords are in the environment (`UNFOLD_SERVER`, `UNFOLD_LISTENER_PASSWORD`,
`UNFOLD_NODOWNLOAD_PASSWORD`, `UNFOLD_ADMIN_PASSWORD`; for xcodebuild with `TEST_RUNNER_` in front).
Without them they are skipped, and they stop on a server that holds any other books.

No other test touches a real server. They read responses recorded from a throwaway local
Audiobookshelf seeded with generated tones:

```bash
scripts/make_test_audio.sh build/abs-books
# start Audiobookshelf from source on 127.0.0.1:13378, then:
python3 scripts/record_fixtures.py http://127.0.0.1:13378 "$PWD/build/abs-books"
```

## Layout

- `UnfoldKit/`: a Swift package with everything that isn't a screen (the Audiobookshelf client,
  sign-in and token refresh, the player's rules, downloads, listening, accounts). Every app shares it.
- `Unfold/`: the iPhone and iPad app, with CarPlay (SwiftUI). Its models, audio, Keychain and
  several screens are shared with the Mac and Apple TV apps (`project.yml` lists which).
- `Mac/`: the Mac app's own screens.
- `TV/`: the Apple TV app's own screens.
- `UnfoldWidgets/`: the widgets.
- `UnfoldTests/`: the app's tests. The package's are in `UnfoldKit/Tests/`.
- `Rough/`: the rough run, see [docs/rough-run.md](docs/rough-run.md).
- `docs/icon/`: the icon's source drawings. `scripts/make_icons.py` draws every icon from them, the Apple TV's layers too.

## License

MIT, see [LICENSE](LICENSE).
