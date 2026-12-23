# Unfold for Audiobookshelf: design

A native SwiftUI audiobook player for Audiobookshelf, built for the App Store: anyone signs in to
their own server. iPhone first, with a two-pane layout for foldable iPhones unfolded; CarPlay
(which also brings it to Apple HomeView); then Mac and Apple TV on the same package.

## Slices

1. **Listen and sync** (built): sign in, browse, stream with resume, progress sync, lock screen and
   background audio.
2. **The two-pane layout and listening controls:** full-width library with the book on the right;
   full-width Now Playing; Details, Chapters and Bookmarks open in the right pane; a toggle to a
   sidebar player. Chapters, speed per book, sleep timer, bookmarks, filters and sort, collections
   and playlists. Going back a little after a
   stop. Planned and waiting on a yes: equalizer, upcoming
   books in a series, playing the next book in a series.
3. **Downloads and offline**, with progress synced on reconnect.
4. **CarPlay and HomeView.** Widgets for the Home Screen and Lock Screen.
5. **Stats and Audiobookshelf's admin tools:** users (list, add, edit type, libraries and
   permissions, reset a password, turn off, delete) and who is listening now; admin only. Planned
   and waiting on a yes: server backups.
6. **App Store readiness:** privacy policy and support pages, a review server, the listing. More
   servers and accounts, OpenID sign-in and custom headers for a reverse proxy before publishing.
7. **Mac.** 8. **Apple TV.**

Out: Audible ratings, per-book notes, podcasts, a separate big-button car mode (CarPlay covers it).

## Rules the code keeps

- https everywhere, the home network included (decided 2026-12-21): http is refused when typed and
  when read back from the Keychain. No self-signed certificates.
- Credentials in one Keychain item, this device only, readable after first unlock. The password is
  never stored.
- Audio streams from the token-free public session route; no token in any URL or log.
- Time listened is time played. Progress syncs every 15 s of listening, on pause and on stop; a
  failed sync carries its time into the next.
- The place heard last wins, by the server's stamp, as Audiobookshelf itself decides it. A place on the
  server counts as this device's own only when it was taken as this device sent it: the same number at
  another time is somebody else's.
- Going back after a stop moves the place, so it has narrow rules: only Play does it (not the end of a
  call), once per stop, only when the place is where the sound stopped on this device, and never further
  back than the time before. The server keeps the true place until the next one is written down. Where
  the sound stopped is kept on the device (`stops.json`), so it holds when Unfold was closed.
- The system is told about the book playing on a change, and at most once a minute for the time left:
  told every second it stops listening. A drag on its bar is for the chapter it showed, which may be
  over when the drag arrives (`NowPlayingFeed`).
- What opens over the tabs has one owner, `Navigation`: the player or a book's page, never both. The
  tabs never read the place, which changes every second; only the small bar does.
- The widgets are told by the app and ask nobody: the file in the App Group holds the book, its
  place, length and speed. No token, address, username or history; the Keychain
  item stays the app's own. A playing book is renewed every 30 minutes and offers Play an hour after
  it was last written, so a crash never leaves it playing.
- No analytics or third-party SDKs.

## Known limits

- A play remembers the last 500 places it sent without an answer, two hours of tries. An older one
  that did reach the server is taken for another device's.
- A place chosen on a book whose audio failed is written down on the phone and goes to the server
  with the next Play, Pause or opening of Unfold, not at once.
