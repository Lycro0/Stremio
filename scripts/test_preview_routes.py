"""Exercise production Slint route changes with a fake decoder on a display."""
from datetime import timedelta
from tempfile import TemporaryDirectory
from time import monotonic

import slint
from test_cinematic_navigation import fixture


def run(ui):
    events = []
    stops = []
    failures = []
    ui.username = "Guest"
    ui.banner_preview_requested = lambda key: events.append((key, monotonic()))
    ui.banner_preview_stop = lambda: stops.append(monotonic())

    def scenario():
        ui.feature_id = "series/first"
        yield 2150
        ui.feature_id = "movie/second"
        start = monotonic()
        yield 2550
        ui.spotlight_trailer = "metadata-arrived"
        yield 1400
        assert not events, events
        yield 1800
        assert len(events) == 1 and events[0][0] == "movie/second", events
        assert events[0][1] - start >= 4.95
        ui.show_details = True
        ui.details_loading = True
        ui.detail_preview_id = "first"
        yield 500
        ui.details_loading = False
        start = monotonic()
        yield 5550
        assert len(events) == 2 and events[1][0] == "detail/first", events
        assert events[1][1] - start >= 4.95
        count = len(stops)
        ui.show_player = True
        yield 500
        assert len(stops) > count
        ui.show_player = False
        ui.banner_trailers = False
        yield 5500
        assert len(events) == 2, events
        print("Preview dwell, canceled selection, late metadata, title route, player takeover and opt-out passed")

    checks = scenario()

    def step():
        try:
            delay = next(checks)
            slint.Timer.single_shot(timedelta(milliseconds=delay), step)
        except StopIteration:
            slint.quit_event_loop()
        except Exception as error:
            failures.append(error)
            slint.quit_event_loop()

    slint.Timer.single_shot(timedelta(milliseconds=850), step)
    ui.run()
    if failures:
        raise failures[0]
    assert checks.gi_frame is None


if __name__ == "__main__":
    with TemporaryDirectory() as d:
        run(fixture(d))
