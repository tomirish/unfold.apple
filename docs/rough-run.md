# The rough run

`scripts/rough_run.sh` uses AudioLibrary harder than anyone would, before a build goes to TestFlight: a
library of 600 books, some with 100 chapters and some in 300 files, a connection that is slow, loses
calls or is gone, and folding and turning while a book plays. A crash or a freeze it finds goes ahead
of every feature.

## What counts as a fault

| Fault | Limit | Why this number |
|---|---|---|
| Crash | One | Nothing excuses one. |
| Hang | The main thread keeps a tap waiting for 500 ms while AudioLibrary is in use. In the package layer, 100 ms of processor time in one go. | Apple's tools call half a second a hang; from about 250 ms people notice. A phone is slower than this Mac and has the screen to draw as well, so work alone gets less. |
| Memory grows | 30 MB more after the last lap than after the second. No play left in memory once the last one is closed. | The first laps fill the cover cache. After that the same books again should cost nothing. |
| More than one player | Places of two sessions while one book plays in peace | A second player is heard as two voices, or moves the place under the first. |
| A place lost | 4 seconds off (one look at the highest speed) after a pause, a change of book or a move by nobody; about 17 after the system closes AudioLibrary (51 allowed, for three closings in a row). A book opened after a stop may begin up to 30 seconds earlier, which is AudioLibrary going back on purpose | A place is written down every 15 seconds and at every pause, so that much can go when AudioLibrary is closed with no warning, and no more. |
| Soft with no reason | Any second below full volume, except in the sleep timer's last 30 while it plays | A fade nothing brought back is a silent book the next morning. |
| Watching for shakes too early | Any second with the sensor on, except in the timer's last two minutes while it plays | It costs battery. |
| Stopped with no reason shown | 90 seconds after the last tap the book that was asked for plays, or the screen says why not. Silence for 60 seconds with a good connection counts too. | A call gives up after 15 seconds and a few of them can follow each other. After that nothing is still on its way. |
| A lost choice | One. In the player's open menu, pressed for 1.3 seconds four times while the book plays | A slow finger is no mistake: 16 of 16 such presses were lost before 2026-12-24, and nothing said so. |
| Busy while paused | On screen 3% of one core, and 3% to draw it, in the background 0.5% and 5 wake-ups a second. From 90 seconds after the last tap or change, at most one call, one write and one change to the screen or the Lock Screen an hour. | Battery drain is what people report most about the other app. In the background a paused app should be asleep. A simulator does not put it to sleep, and keeps an audio thread of its own running that is told apart and not counted. |
| Busy while playing | 400 calls an hour; in the background 5% of one core | One place every 15 seconds is 240 calls an hour. |

## The two layers

**Package** (`Rough/`, a package of its own). UnfoldKit's own sources, compiled in through a link,
with a made-up server that keeps Audiobookshelf's listening rules, a made-up audio engine, and one
person with a phone for 12 hours per seed. Time is virtual (`VirtualTime.swift`): it passes only when
nothing is left to do, everything runs on one thread in one order, and so a seed gives the same run
every time. The person fills Up Next, scrubs to the last seconds of books and taps while the next one
opens; the made-up phone gives 28 seconds without sound, as a locked one does. `Rough/.build/release/Rough --seeds 7-7 --story` tells what led up to a fault, and
`--follow book-25` prints every tap, every call and every change of that book's place.

It hooks the Swift runtime (`swift_task_enqueueGlobal_hook`, which exists for tests like this) and
declares its own `Task.sleep`. A runtime without the hook stops it with a message.

**Simulator** (`Rough/project.yml`, `Rough/rough_sim.py`). The real app under another name and id:
`Simulator/Local.swift` only sends its calls and streams to a stand-in server on this Mac, puts two
downloaded books on the phone, and watches the main thread. A UI test uses it roughly for ten
minutes. Before the first lap it puts the lists of Settings and the Library away and brings them back while
the phone folds and turns; the button for it has to be there afterwards and do both. The first lap has the slow presses in the player's menu, which no other test covers: run this
layer after any change to the player's controls or its menu. The figures come from the kernel's counters for the process, the ones behind Xcode's gauges
(`proc_pid_rusage`), from `sample` for the stack of a stuck main thread, and from the system's
crash reports. A wait that XCUITest causes by reading the screen, or that comes while the Mac itself
is late, is told apart and not counted.

A wait that begins once AudioLibrary is leaving the screen is no fault either, and is printed on a line of its
own ("leaving the screen, not counted"). It is the system laying the app out again for the app switcher:
measured on 2026-12-24, a bare page with tabs and a list waits 352 ms folded and 396 ms open, AudioLibrary's
Home 365 and 394, and AudioLibrary with the player open 492 and 855. In the run itself, with 600 books, it was
0.7 to 1.6 seconds. Much more than that is worth a look. AudioLibrary says when it is leaving, gone and back. A
wait that began before it was leaving stays a fault, however far it runs on, and so does one while
something only covers AudioLibrary for a moment.

After a fold or a turn the test taps a button only once it has lain still for a whole second: the screen
may begin to move up to a second after it was told to. While it folds no button can be touched, so one
counts as missing only after three seconds. One that moves away all the same is tried again, and after
three times left alone, with a note.

XCTest waits before and after each tap until every animation has ended, and it knows that by counting: one up
when an animation of UIKit's begins, one down when it ends. After a fast fold and turn, Core Animation at times
tells the beginning of one animation twice and its end once. Then the count never gets back to nothing, and each tap
waits 60 seconds ("App animations complete notification not received"). Seen on 2026-12-24: the count stood at 1, no
layer had such an animation any more, and the app took 0.7% of a core and drawing it 0.02%, as in a healthy run. One of UIKit's that
really never ends looks the same to XCTest, but costs: in a bare app 14% of a core to draw it. So when a tap has
waited that long, the run pauses the book, leaves AudioLibrary alone for 30 seconds, measures both, and starts it again.
Over the limit it is a fault; under it the report has a note. An animation the app draws itself (11% in the app,
in the same bare app) XCTest does not count at all: the 30 seconds paused on screen at the end find that one, if
it still runs then.

It does not cover downloading (a background session needs https; the downloaded books are put there),
CarPlay, or anything only a phone shows: battery, heat, memory pressure, real calls and headphones.
