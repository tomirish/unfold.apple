# AudioLibrary for Audiobookshelf: design

The app was called Unfold until 2026-12-31; the code keeps that name.

A native SwiftUI audiobook player for Audiobookshelf, built for the App Store: anyone signs in to
their own server. iPhone first, with a two-pane layout for foldable iPhones unfolded; CarPlay
(which also brings it to Apple HomeView); then Mac and Apple TV on the same package.

## Slices

Status: all built but slice 6 and what is marked as waiting on a yes.

1. **Listen and sync:** sign in, browse, stream with resume, progress sync, lock screen and
   background audio.
2. **The two-pane layout and listening controls:** full-width library with the book on the right;
   full-width Now Playing; Details, Chapters and Bookmarks open in the right pane of a window on
   its side, and in an upright one the lists take the cover's place. Chapters, speed per book, sleep timer, bookmarks, filters and sort, collections
   and playlists. Going back a little after a stop. Planned and waiting on a yes: equalizer.
   **Up Next** (rules below): the listener's picks, then the rest of the series.
3. **Downloads and offline**, with progress synced on reconnect.
4. **CarPlay and HomeView.** Widgets for the Home Screen and Lock Screen.
5. **Profile, with what was listened to, and Audiobookshelf's admin tools:** users (list, add, edit type and
   download permission, reset a password, turn off, delete), who listened last and to what, and a page for each
   with their numbers and books, where a pencil opens the changes; admin only. Planned
   and waiting on a yes: server backups.
6. **App Store readiness:** privacy policy and support pages, a review server, the listing. More
   servers and accounts, OpenID sign-in and custom headers for a reverse proxy before publishing.
7. **Mac:** the iPad's own pages in a frame made for the Mac (window, sidebar, toolbar, player bar, Settings window,
   menus), so that a later change reaches both. A mini player stands in the place of the big window, as in Apple Music: there is
   never one beside the other, and the page that was open comes back with the big one.
8. **Apple TV.**

Out: Audible ratings, per-book notes, podcasts, a separate big-button car mode (CarPlay covers it).

## Rules the code keeps

- https everywhere, the home network included (decided 2026-12-21): http is refused when typed and
  when read back from the Keychain. No self-signed certificates.
- Credentials in one Keychain item, this device only, readable after first unlock. The password is
  never stored.
- Audio streams from the token-free public session route; no token in any URL or log.
- Time listened is time played. Progress syncs every 15 s of listening, on pause and on stop; a
  failed sync carries its time into the next.
- What waits on the device goes out when the network is back, on opening, and every three minutes while AudioLibrary
  is open and something waits (`SyncModel.tick`). That retry leaves out a book the server said no to: three
  times no puts a book off for a day, and it must not use them up by itself.
- A record without an answer from `/api/session/local` goes there again until one comes: the server knows it by
  its id and counts it once. On the open session it would count twice.
- The sync sign (`SyncModel`, `SyncSign`) knows five states: sending, waiting, no server, refused, all there, in this order. The
  book playing counts as waiting only once a send of it failed, and Sending shows only after a second, so the
  sign doesn't flicker. The retry shows nothing. The last sync is when the server last took something, or
  told every place with nothing waiting here (`synced.json`). The Library shows nothing when all is
  there, else Syncing…, Offline or Waiting in gray (with no signal nothing is wrong) or Not Synced in red; a
  green check is in Settings only, on the Server row and its page, as a check on a cover means finished. `SteadySign` keeps it from flickering:
  Syncing… after 1.5 seconds and for one at least, Offline after three.
- The place heard last wins, by the server's stamp, as Audiobookshelf itself decides it. A place on the
  server counts as this device's own only when it was taken as this device sent it: the same number at
  another time is somebody else's.
- Going back after a stop moves the place, so it has narrow rules: only Play does it (not the end of a
  call), once per stop, only when the place is where the sound stopped on this device, and never further
  back than the time before. The server keeps the true place until the next one is written down. Where
  the sound stopped is kept on the device (`stops.json`), so it holds when AudioLibrary was closed.
- The system is told about the book playing on a change, and at most once a minute for the time left:
  told every second it stops listening. A drag on its bar is for the chapter it showed, which may be
  over when the drag arrives (`NowPlayingFeed`).
- What opens over the tabs has one owner, `Navigation`: the player or a book's page, never both. The
  tabs never read the place, which changes every second; only the small bar does.
- The widgets are told by the app and ask nobody: the file in the App Group holds the book, its
  place, length and speed, and the title and author of the next three. No token, address, username or history; the Keychain
  item stays the app's own. A playing book is renewed every 30 minutes and offers Play an hour after
  it was last written, so a crash never leaves it playing. A field added to the file is optional: the
  widgets may read one an older version wrote. The picked color is a file of its own (`color.json`): it belongs
  to the device, so it stays when the account signs out.
- The car has three tabs since 2026-12-31. Continue is the book the listener is in with Up Next below it, New the same
  list as on the phone. Library has a tile for all books and for each list the phone shows, in its order (`CarListing.tiles`),
  without those that have a tab. A tile opens its list, a series, a person or a list its books, and a tap on a book plays it.
  With no connection New has only what is downloaded, and Library is the downloaded books themselves, in the order of
  their series. How many tabs it takes is the system's say (`CPTabBarTemplate.maximumTabCount`), and it ends an app that
  gives it more: with fewer places New goes first. An audio app may stack five templates, and the deepest way here has four.
- A list in the car is filled again only when its books change; the time heard changes in its row.
- The sleep timer alone decides how loud the sound is and whether the accelerometer is on, so every
  way out of its last stretch brings back the full sound (`SleepWatch`). The true stopping place is
  saved; the rewind after sleep comes with the next Play, is never added to another rewind, and is
  left out when another device moved the book or the listener chose a place.
- Playback history is for undoing a jump, not for stats: 100 lines a book, 30 days, on this device
  alone. No server is told or asked, and Sign Out removes it.
- Mark as Finished and its Undo go through the kept listening records, so they work with no
  connection.
- No analytics or third-party SDKs.

## Who may move the place by itself

`Player` alone decides where the listener is. A move that nobody made with a finger is one of these. At
Play they are looked at in this order, and the first that moves the place rules out the rewind:

| Order | Rule | When | What it does | Not when |
|---|---|---|---|---|
| 1 | Another device | At Play after a pause of more than a minute, and whenever a place sent is answered with a newer one | Goes to the server's place, says so and offers the way back | The listener chose a place meanwhile: that is kept. Five minutes heard here without the server also win |
| 2 | Rewind | Only when the listener presses Play: 5 to 30 seconds for having been away, 0 to 300 after sleep, and the longer of the two | Goes back, never further than the Play before did | The place is not the one where it stopped (rule 1, a skip, the slider); after a call; when a book follows by itself |
| 3 | From the stream to the file | At Play after rules 1 and 2, and at a new file of the book | Changes where the sound comes from. The place stays | The download has other files than the play |
| 4 | End of a chapter, asleep | When the timer stops the book there | Puts the place on the start of the next chapter, up to three seconds back | A timer in minutes: the place stays where the sound stopped |
| 5 | The next book | At the end of a book, never earlier | Opens it at its own place, or at its beginning when it was finished | The timer is set to the end of a chapter, a file was cut short, or the listener did something in between |

- Rule 2 needs the stop written down before Play, and rule 4 comes before that: `halt` puts the place
  right, then notes the stop.
- The server hears of a rewind with the next place written down, so the true stopping place stays there
  until Play.
- Rules 1 and 2 are lines in the playback history. Rule 4 is part of its "slept" line.
- What the listener does goes through `Player.step`. Rules 1 and 2 and every step go through
  `Player.move(to:because:)`, which tells the history and the sleep timer.

## Known limits

- A play remembers the last 500 places it sent without an answer, two hours of tries. An older one
  that did reach the server is taken for another device's.
- A place chosen on a book whose audio failed is written down on the phone and goes to the server
  with the next Play, Pause or opening of AudioLibrary, not at once.

## Up Next

- **What plays:** the listener's picks in their order, then the later books of the series, by number.
  At the end of a book the first of them starts, unless the sleep timer was set to the end of a
  chapter; a timer with minutes left goes on in the next book. The rule is
  `UpNextModel.next(whenSleepIs:)`. A file cut short never moves on.
- **On a locked phone:** there is no sound between two books, so AudioLibrary asks the system for time, from
  the end of one to the first sound of the next (`BackgroundTime`). If that runs out the change is
  called off and the player says so; nothing starts by itself later.
- **Where it is kept:** the picks are an Audiobookshelf playlist, private to the person, one for each
  library. AudioLibrary knows it by its description, since a name can be changed or be taken already; of
  two, the oldest counts. The series is worked out on each device and is in no playlist. The server
  deletes a playlist with its last book, so the next pick makes a new one.
- **Series:** left out are finished books, books whose files are gone, books without a number (the
  order would be a guess) and a second edition of the same number. Of several series, the one that
  goes on and was heard most. A book in no series leads back to the series heard in the last 30 days.
- **Heard again:** a book that was finished when it was opened means the series is heard again, and
  its finished books count too, until a book not yet finished is opened. Only the device knows this.
- **Speed:** a book with no speed of its own takes that of the book before it in the series.
- **Voice Boost:** one switch in the speed menu, kept and handed on as the speed is; no equalizer and no
  levels. `VoiceBoost` (UnfoldKit) cuts rumble, adds a little presence, lifts quiet speech by about 8 dB and
  loud speech by 1 to 2, and holds every sample under -1 dB. It works in an audio tap on the track
  (`VoiceBoostTap`), before speed and volume, so the sleep timer's fade is as it was. Off, there is no tap.
- **Picks:** a pick leaves the list when it begins to play. A finished book can be picked and plays
  from its start.
- **Continue the series:** one switch, on at first. Off, only the picks play on.
- **From a playlist or a collection:** the books after the one tapped go before the picks, which stay:
  a list cleared by a tap can't be had back. The playlist itself is only read.
- **No connection:** the last list is kept on the device. The next book plays if it is downloaded;
  if not, playing stops there rather than skip a book. Adding and reordering need the server.

## Downloads that keep up with Up Next

- **The book being heard** comes too, before the others and by the same settings: a connection that
  drops then costs nothing. Once it is here its files take over from the stream, at the same place, with
  the next Play or the next file of the book, never in mid-sentence.
- **Settings:** how many books ahead come by themselves (Off, 1, 2, 3, 5, All; 2 at first), whether
  they may use cellular data (no at first), and whether finished books leave the device (yes at first).
  Low Data Mode always holds these downloads back. A download someone asks for uses any connection.
- **When:** once five minutes of a book, or half of a short one, are behind the listener. Until then
  nothing comes and nothing is stopped. After that, what came for a series left behind is stopped;
  whole books stay.
- **How:** in reading order, up to 100 files at a time, since a transfer begun while AudioLibrary is in the
  background may wait for Wi-Fi and power. So several books can arrive at once. The one that plays
  first has the highest priority, which is a wish: the system and the server decide.
- **Room:** 5 GB always stay free, for photos and a system update, by the system's figure for important
  use and with what is still to come of other books counted in.
- **Fewer or Off:** fewer stops what has not begun to arrive; Off stops all that came by itself. A
  download taken back doesn't come again until it is asked for or its series is started again: on
  coming back from another series, or on going back in it.
- **Finished books:** one heard to its end on this device goes once the server has the finish and all
  listening, however it was downloaded. Not the book in the player, one up next, one finished before the
  setting was turned on, one downloaded again after it was finished, or one finished on another device.
- **The Downloads screen** groups by series with no server: each download keeps its series and number.
  A download can be paused, stopped or tried again. Paused, it keeps the files that are here; the
  system may drop the part of a file it holds.

## What comes with a book (since 2026-12-30)

- **For looking at while listening:** the PDF of an audiobook, with its maps and tables, and its EPUB (since 2027-01-01, below). Other
  ebooks go to another app by the system's share sheet.
- **Where it is told of:** `libraryFiles` and `media.ebookFile` of the item (`BookFile`). The answer to Play has the
  item too, so the player knows its PDFs without a call of its own, and a download has them in its manifest.
- **The server's name for a file is text.** On the device it is `extra-<number>.<format>`, and a number that is not plain is
  left out. Another app gets the file under the title of its book (`BookFile.sharedName`).
- **With a download:** the PDFs are asked for with the audio, at the lowest priority. They count in no progress, a book is complete without them, and
  one that fails is told nobody (`DownloadsModel.fetchPDFs`). A file the server refuses is asked for again when AudioLibrary opens
  the next time; one lost with the connection, when that is back. A book's page that names other files than its download
  has brings the download up to date.
- **Without one** it is fetched into a file for as long as it is open (`OpenedFile`), and what a closed AudioLibrary left goes at the next start.
- **The page left** is on the device only (`PDFPlaces`). The server has one reading place for a book, on the record
  of the listening place, so it is never written.
- **Over everything:** `Navigation` holds the open file and what it lies over, so it stays open when the phone folds. Two
  pages stand side by side where the window lies on its side and is no phone's (`PDFPages.isTwoWide`), both whole.
- **Links** open on a tap, and only web addresses.

## The reader for ebooks (2027-01-01)

Over everything and with the small player at its foot, as the PDF is. Pages and no scrolling, as in a book. Left out on purpose:
highlights, sending the page to the server, and following the audio.

- **The file** is read entry by entry (`ZipArchive`), and nothing of it is unpacked onto the device. `Ebook` has the order of the
  chapters, the contents page (EPUB 3's, else EPUB 2's) and the search.
- **A page** is a column of a web view (`EbookScript`), one or two to the window: two from 700 points of width. One chapter file is loaded
  at a time. WebKit shows XHTML with a mistake as an error, so such a page is given to it as HTML.
- **The place** is a count of letters in a chapter, without spaces and with a picture as one (`EbookPlace`). The search counts in Swift
  (`EbookText`) and the page in its script: both must count the same way. It changes only when the reader turns, so a phone
  that folds and unfolds is at the same page after.
- **How far the book is** counts the size of the chapter files: the pages of a chapter are known only once it is laid out.
- **An EPUB is not trusted.** Its scripts never run, and ours lives in a content world of its own. Every file comes from the archive through
  `EbookFiles`. A rule list stops every other address, and each page's Content-Security-Policy does it again: the policy alone lets
  `preconnect` by. The data store is not kept. Only the chapter the reader asked for may load; a tapped web link opens in the browser.
  Archives have limits on the count, the sizes and the growth of their entries, and XML that defines entities is refused.
- **What it can't show** says why and offers to share: copy protection, pages of a fixed size, a damaged file. Books that are read from
  right to left have their pages in the order of the others.

## The Library

One page since 2026-12-29, in place of Home, Library and Search.

- **From the top:** the library's name with the sort button, the books in progress as cards, the search, a box for each list, all books. AudioLibrary always opens here, on the books.
- **The cards** (`CardDeck`) are the books in progress, the latest heard first. The finger decides which one is on
  the screen: a book that starts moves none while they are looked at, and the order is made anew when the page
  comes back. A book started elsewhere meanwhile is then the one shown. What plays after a
  book is in Up Next, which has its box: no card says it a second time (2026-12-31).
- **The line on top** takes the place of search and boxes once they are scrolled away, and stands above every list.
  It lies over the books and takes no room of its own, so nothing moves when it comes.
  At the right it ends where the covers end, also beside the camera of a closed Duo.
- **Which lists, in which order** (`ListLayout`) is one choice for boxes and line, kept on the device. Hiding one
  takes away its box and its word; what leads there from elsewhere still does. A new listener starts with Series,
  Authors, Ebooks, New, Up Next and Downloads. Whoever had AudioLibrary before keeps every box, with New after them:
  the choice is written down at the first start, because an older version kept none until something was changed.
- **New** (`BrowseModel.newest`) is the 50 books added to the library last, the newest first, whatever the filter says.
  The car has the same list. With no connection it is the downloaded books, the last downloaded first. Its box has no number.
- **Ebooks** (`BrowseModel.ebooks`, 2027-01-01) is every book with something to read, by title: the server's filters `ebook` (the
  main file) and `supplementary` (comes with an audiobook), joined. It is asked after the books are there, and only for who has the
  box or opens the list, and again when the library has other books. With no connection it is the downloaded books that have one. A server that
  doesn't know a filter answers with all its books, and then only those count whose row names an ebook. The car has no tile for it.
- **The small bar** is away only while the card of its own book, or on a wide page the player, is on the screen. Between shown and gone there is a
  stretch where it stays as it was, so it can't flicker. On iOS 26.0 it always stays.
- **Discover** (`DiscoverModel`) stands there with nothing in progress: books that were not started, of a series the
  first one only, and none of a series that was begun. Their order comes from the day and the book's id, so it
  holds for a day. It is worked out on the device, beside the screen: after a load, when a book is begun or
  finished (`LibraryModel.turns`), and when Up Next changes. Never as a place moves on.
- **A wide page** (since 2026-12-30) has the books on the left and the player on the right, `NowPlayingView` itself:
  there is one player, never a second arrangement. What is opened takes its place, with the small bar below, and Back
  or the bar brings it back. Every page there has the list's button, first in its bar. The list put away, the same player has the whole page, cover and controls meeting at the
  open Duo's fold (`HalfPlace`). Its lists take the cover's place beside the list, so no sheet lies over the fold.
  Nothing loaded, it shows the book heard last (`WaitingBook`) from what the library knows: no session, no sound,
  until Play. The other books in progress are **Also Started**, above all books. Profile and Settings keep the small
  bar, and the player opens over them.
- **Series, authors and narrators** are worked out on the device from the list of books, beside the
  screen (`BrowseModel`): what was there stays until the new is ready, and another library's is never
  shown. Offline the downloads stand in, with their own series and narrators, and those begun are Continue Listening. A series whose name has a
  comma is then known only if the server named it since AudioLibrary was opened.
- **Search** looks in everything. An author stands on top, with their series and books below those
  found by their own name; one or two letters, or letters inside a name, bring the author alone.
- **One word for one thing** (2026-12-31), on every device: "Name · Book 4"; Play, Resume or Listen Again (`playWord`); Downloads is the place
  and Downloaded the state; Add to Up Next and Take Off Up Next; a menu has Play Now, Up Next, Finished in that order. A book not begun has
  its length, at any speed and without "left"; one without audio has no time at all (`LibraryModel.leftText`).
- **List or covers** is remembered by each screen (`BookLayouts`).
- **Each list** comes back at the order and the place it was left at, folded or open (`ScrollPlaces`). What is
  opened from it is one path, beside the page where there is room.
- **Play on a row** starts the book and leaves the list. In a list of the server's, the books after it go
  to Up Next. **A series has one line that plays:** Start, Next, Resume, or Listen Again, which asks first.
- **Profile** (2026-12-31) is the other tab: the person and their books, and nothing measured but three numbers. Every book marked
  finished counts, for years of old ones are moved over by hand. Recent Books are only those listened to, by when they were heard
  last: by the last ten sessions, by where this device stopped if that is the place still, and only then by the server's
  stamp, which moves when a book is only touched. `ListeningRecap` works it out without paging through sessions.
- **Listening Stats** (2026-12-31) is a page on top of it with all that is measured. The bars go through a short sound wave into every new
  picture, and keep it up while the server looks; with Reduce Motion they fade. A week and a month have their books, which
  take the sessions of that time. A tapped book has the bars to itself, across months: the server gives the sessions of one
  book, and only for one it has lost all sessions are searched, up to a bound, and the page says so. A year and all
  time have facts in place of figures. In a year a book makes one when it is marked finished and a third of it was heard; for all time every finished
  book does, for years of old ones are moved over, and without the library those facts are left out.
- **Settings** are the third tab, and on a wide page the rows stand beside the open one. Trouble
  with sending is on the Server row, and on Profile itself as soon as something waits or was refused.
- **Bookmarks and Downloads** are lists here too. The options of the downloads and the room they take are under
  Settings, so there is one list of the books.
- **Lists** are only shown and played. Making and changing them is still to come.
- **Covers** are kept as pictures in 80 MB, no larger than their place. Six come at a time, and one
  scrolled past is not fetched (`CoverShelf`).
