"""What the simulator layer makes of its figures. rough_run.sh runs this before every simulator run."""

import tempfile
import unittest
from pathlib import Path

from rough_sim import Meter, judge, state


class Idle(unittest.TestCase):
    def judged(self, screen, share=0.05, wakes=1.0, audio=0.0):
        """30 seconds paused in the background, from second 100, at so much of a core."""
        state.now = lambda: 200
        state.parts = [
            (0, "calm"),
            (50, "paused-on-screen"),
            (100, "paused-in-background"),
            (130, "playing-in-background"),
            (165, "end"),
        ]
        state.screen = [(at, what, at) for at, what in screen]
        state.hangs, state.notes, state.reports = [], [], []
        meter = Meter(Path(tempfile.gettempdir()))
        meter.pids = [1]
        meter.samples = [
            (t, 1, t * share / 100, 100.0, t * wakes, t * audio / 100)
            for t in range(0, 200, 2)
        ]
        return [f for f in judge(meter, [], True, False)[0] if "background" in f]

    def test_a_sleeping_app_is_no_fault(self):
        self.assertEqual(
            self.judged([(99, "left"), (131, "back"), (133, "left"), (166, "back")]), []
        )

    def test_an_app_still_on_screen_was_not_measured_in_the_background(self):
        found = self.judged([])
        self.assertEqual(len(found), 2)
        self.assertTrue(all("never left the screen" in f for f in found), found)

    def test_an_app_that_came_back_too_early_was_not_either(self):
        self.assertEqual(
            len(
                self.judged([(99, "left"), (110, "back"), (133, "left"), (166, "back")])
            ),
            1,
        )

    def test_waking_all_the_time_is_a_fault(self):
        away = [(99, "left"), (131, "back"), (133, "left"), (166, "back")]
        self.assertIn("21 wake-ups", self.judged(away, wakes=21)[0])

    def test_the_simulators_audio_thread_is_not_unfolds(self):
        away = [(99, "left"), (131, "back"), (133, "left"), (166, "back")]
        self.assertEqual(self.judged(away, share=0.7, audio=0.4), [])
        self.assertEqual(len(self.judged(away, share=0.7, audio=0.1)), 1)

    def test_a_lost_choice_is_a_fault_also_when_the_time_ran_out(self):
        self.judged([])
        state.notes = [(60, "slow-press", "lost", "4-of-4")]
        faults = judge(Meter(Path(tempfile.gettempdir())), [], True, True)[0]
        self.assertTrue(any("4 of 4 slow presses" in f for f in faults), faults)


class Leaving(unittest.TestCase):
    """Unfold is covered at second 5 and comes back, leaves at second 10 and is back at 40."""

    def judged(self, began, took=700):
        state.now = lambda: 200
        state.parts = [(0, "rough")]
        steps = [(5, "leaving"), (6, "active")]
        steps += [(10, "leaving"), (11, "left"), (40, "back"), (41, "active")]
        # Told over the network, which may be late and in another order.
        state.screen = [(100 - at, what, at) for at, what in steps]
        state.hangs = [(began + took / 1000, "rough", took, 600, 0, began)]
        state.notes, state.reports = [], []
        faults, lines = judge(Meter(Path(tempfile.gettempdir())), [], True, False)
        return (
            [f for f in faults if f.startswith("hang")],
            [line for line in lines if line.startswith("leaving")],
        )

    def test_a_wait_in_use_is_a_fault(self):
        for began in (2, 5.5, 8, 40.1, 60):
            self.assertEqual(
                [len(found) for found in self.judged(began)], [1, 0], began
            )

    def test_a_wait_that_began_in_use_and_runs_into_leaving_is_a_fault(self):
        self.assertEqual([len(found) for found in self.judged(9.9, 2000)], [1, 0])

    def test_a_wait_that_began_while_leaving_is_only_told(self):
        for began in (10.2, 11.1, 30, 39.8):
            self.assertEqual(
                [len(found) for found in self.judged(began)], [0, 1], began
            )

    def test_a_wait_that_ran_on_after_the_return_says_so(self):
        self.assertIn("after it was back", self.judged(39.8)[1][0])
        self.assertNotIn("after it was back", self.judged(30)[1][0])


if __name__ == "__main__":
    unittest.main()
