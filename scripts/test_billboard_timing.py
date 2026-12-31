"""Run from the repository root with slint==1.17.1b2 and a display.

Use the production timer and two static icons to simulate decoder frame
updates. Change selection after 8 seconds, deliver the first frame at 13
seconds and interrupt playback from 20 to 24 seconds.
"""
import time
from datetime import timedelta
from pathlib import Path
from shutil import copytree
from tempfile import TemporaryDirectory

import slint


def scenario(window):
    start = time.monotonic()
    phases = [(8, "manual"), (13, "trailer"), (20, "buffering"), (24, "resumed")]
    events = []

    def step():
        elapsed = time.monotonic() - start
        while phases and elapsed >= phases[0][0]:
            _, phase = phases.pop(0)
            print(phase, round(elapsed, 2), flush=True)
            if phase == "manual":
                window.ident = "B"
            if phase == "trailer":
                window.visible_trailer = True
        if elapsed < 20 or elapsed >= 24:
            window.odd = not window.odd
        if window.advances or elapsed > 52:
            if window.advances:
                events.append(elapsed)
            slint.quit_event_loop()
            return
        slint.Timer.single_shot(timedelta(milliseconds=90), step)

    slint.Timer.single_shot(timedelta(milliseconds=200), step)
    window.run()
    assert len(events) == 1 and events[0] >= 36.7, events
    print(f"Passed manual selection, first frame, buffering and rotation at {events[0]:.2f}s")


if __name__ == "__main__":
    with TemporaryDirectory() as tmp:
        ui = Path(tmp) / "ui"
        copytree("app/ui", ui)
        (ui / "imported_fonts.slint").write_text("export component Fonts {}")
        probe = ui / "test.slint"
        probe.write_text("""
            import { Billboard } from "components/billboard.slint";
            export component Test inherits Window {
                in-out property <string> ident: "A";
                in-out property <int> advances;
                in-out property <bool> visible-trailer;
                in-out property <bool> odd;
                in-out property <bool> enabled: true;
                width: 960px; height: 420px;
                Billboard {
                    unit: 13px; count: 3; index: 1;
                    card: {id: root.ident, title:"Preview",media-type:"movie"};
                    critics: "97"; audience:"54"; score:"8.1"; community:"84%"; more:"74";
                    rotate-allowed: root.enabled;
                    trailer-visible: root.visible-trailer;
                    trailer-frame: root.odd ? @image-url("assets/images/ratings/rating-imdb.png") : @image-url("assets/images/ratings/rating-letterboxd.png");
                    changed-title(i) => { root.advances += 1; }
                }
            }
        """)
        scenario(slint.load_file(str(probe)).Test())
