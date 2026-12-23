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
   and playlists. Planned and waiting on a yes: equalizer, smart rewind after a pause, upcoming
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
- The widgets are told by the app and ask nobody: the file in the App Group holds the book, its
  place, length and speed. No token, address, username or history; the Keychain
  item stays the app's own. A playing book is renewed every 30 minutes and offers Play an hour after
  it was last written, so a crash never leaves it playing.
- The sleep timer alone decides how loud the sound is and whether the accelerometer is on, so every
  way out of its last stretch brings back the full sound (`SleepWatch`). The true stopping place is
  saved; the rewind after sleep comes with the next Play, is never added to another rewind, and is
  left out when another device moved the book or the listener chose a place.
- Playback history is for undoing a jump, not for stats: 100 lines a book, 30 days, on this device
  alone. No server is told or asked, and Sign Out removes it.
- Mark as Finished and its Undo go through the kept listening records, so they work with no
  connection.
- No analytics or third-party SDKs.

## Known limits

- A play remembers the last 500 places it sent without an answer, two hours of tries. An older one
  that did reach the server is taken for another device's.
- A place chosen on a book whose audio failed is written down on the phone and goes to the server
  with the next Play, Pause or opening of Unfold, not at once.
