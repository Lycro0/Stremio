"""Run with slint==1.17.1b2 and a display (or xvfb-run -a).

Drive the public Slint command just downstream of the winit key map. The
viewport probes live only in a temporary copy so they cannot ship in the app.
"""
from datetime import timedelta
from pathlib import Path
from shutil import copytree
from tempfile import TemporaryDirectory

import slint


def fixture(directory):
    ui = Path(directory) / "ui"
    copytree(Path(__file__).resolve().parents[1] / "app/ui", ui)
    (ui / "imported_fonts.slint").write_text("export component Fonts {}")
    rows = ",".join(
        '{title:"Row %d",catalog-index:%d,items:[{id:"id",title:"Test",media-type:"series"}]}' % (i, i)
        for i in range(26)
    )
    episodes = ",".join(
        '{title:"Episode %d",episode-num:%d,id:"e%d",source-index:%d}' % (i, i, i, i - 1)
        for i in range(1, 91)
    )
    app = ui / "app.slint"
    source = app.read_text().replace("opening-card: true", "opening-card: false")
    source = source.replace("board-sections: [];", f"board-sections: [{rows}];")
    source = source.replace("detail-episodes: [];", f"detail-episodes: [{episodes}];")
    source = source.replace("export component MainWindow inherits Window {", """
        export component MainWindow inherits Window {
            out property <float> board-y: root.board-scroll-y / 1px;
            out property <float> episode-y: KeyboardScroll.episode;
            out property <float> bottom: KeyboardScroll.bottom;
            public function focus-search-field() { root.search-focus-request += 1; }
    """)
    app.write_text(source)
    global_file = ui / "components/keyboard_scroll.slint"
    global_file.write_text(global_file.read_text().replace("export global KeyboardScroll {", """
        export global KeyboardScroll {
            in-out property <float> bottom;
            in-out property <float> episode;
    """))
    for page in ("board", "details"):
        file = ui / "pages" / f"{page}.slint"
        marker = "private property <int> scroll-generation: KeyboardScroll.generation;"
        observe = "KeyboardScroll.episode = self.watch-y;" if page == "details" else ""
        file.write_text(file.read_text().replace(marker, marker + """
            private property <float> watch-y: self.viewport-y / 1px;
            changed watch-y => {
                KeyboardScroll.bottom = (self.height - self.viewport-height) / 1px;
                %s
            }
        """ % observe))
    return slint.load_file(str(app)).MainWindow()


def scenarios(ui):
    assert ui.scrolling_enabled
    ui.focus_search_field()
    yield
    assert not ui.scrolling_enabled, "search must keep its editing keys"
    ui.focus_app_shortcuts()
    yield
    assert ui.scrolling_enabled
    for pane in ("board_y", "episode_y"):
        if pane == "episode_y":
            ui.detail_title = "Demo"
            ui.detail_is_series = True
            ui.show_details = True
            yield
        assert ui.scrolling_enabled
        for command in (2, 2, -2, 3, -3, 1, -1):
            before = getattr(ui, pane)
            ui.scroll_page(command)
            yield
            after = getattr(ui, pane)
            if command == 3:
                assert ui.bottom < 0 and abs(after - ui.bottom) < 1, (pane, after, ui.bottom)
            elif command == -3:
                assert after == 0
            else:
                assert (before - after) * command > 0, (pane, command, before, after)
            if pane == "episode_y":
                assert ui.board_y == 0, "list behind Details moved"
    ui.detail_active_episode_idx = 65
    yield
    assert ui.episode_y < -3000, "selected episode was off screen"
    ui.detail_episode_search_query = "e03"
    yield
    assert ui.episode_y == 0, "search should start at the first match"
    ui.detail_episode_search_query = ""
    yield
    assert ui.episode_y < -3000, "clearing search should reveal the selected episode"
    ui.detail_active_episode_idx = 0
    yield
    ui.scroll_page(3)
    yield
    assert ui.episode_y < -3000
    ui.detail_active_season = 2
    yield
    assert ui.episode_y == 0, "switching seasons must reset a scrolled list"
    ui.show_player = True
    yield
    assert not ui.scrolling_enabled, "player must keep playback keys"


def run(ui):
    ui.username = "Guest"
    checks = scenarios(ui)
    failures = []

    def step():
        try:
            next(checks)
            slint.Timer.single_shot(timedelta(milliseconds=350), step)
        except StopIteration:
            slint.quit_event_loop()
        except Exception as error:
            failures.append(error)
            slint.quit_event_loop()

    slint.Timer.single_shot(timedelta(milliseconds=750), step)
    ui.run()
    if failures:
        raise failures[0]
    if checks.gi_frame is not None:
        raise RuntimeError("Window closed before navigation checks finished")
    print("Passed scroll bounds, repeated pages, pane isolation, search and playback focus")


if __name__ == "__main__":
    with TemporaryDirectory() as directory:
        run(fixture(directory))
