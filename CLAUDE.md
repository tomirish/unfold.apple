# unfold.apple

Unfold for Audiobookshelf. Design notes: claude.agent `proposals/2026-12-05-unfold.md`.
App ID `net.tomirish.unfold`, team A5G72P85PQ, CarPlay Audio on. TestFlight groups `beta` (Tom,
every build) and `ethan` (pushed on purpose).

- Built to be published on the App Store (Tom, 2026-12-13): nothing specific to our network in
  the app; anyone signs in to their own Audiobookshelf server.
- One SwiftUI app: a shared core (Audiobookshelf client, downloads, player) with iPhone, Mac and
  Apple TV screens on top. CarPlay is iPhone only, and it is how Unfold reaches Apple HomeView.
- Public repo: no secrets, internal hostnames or personal data in the tree; run gitleaks before
  every push.
- No app code yet. Departs from the repo standard until the Xcode project lands: no CI (nothing
  to build), and that first commit adds it.
