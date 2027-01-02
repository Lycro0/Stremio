"""Interact with the installed signed app through its accessibility bounds."""
from pathlib import Path
import re
import subprocess
import sys
import time
import xml.etree.ElementTree as xml


def shell(*args):
    return subprocess.check_output(["adb", "shell", *map(str, args)], timeout=32)


def tree(name):
    time.sleep(0.7)
    shell("uiautomator", "dump", "/sdcard/control.xml")
    data = shell("cat", "/sdcard/control.xml")
    Path("smoke", name + ".xml").write_bytes(data)
    root = xml.fromstring(data)
    assert all("android.widget.Popup" not in node.get("class", "") for node in root.iter())
    return root


def tap(root, label):
    for node in root.iter("node"):
        if node.get("content-desc") == label or node.get("text") == label:
            x, y, right, bottom = map(int, re.findall(r'\d+', node.get("bounds")))
            print("Tap", label, x, y, right, bottom, flush=True)
            shell("input", "tap", (x + right) // 2, (y + bottom) // 2)
            return
    raise AssertionError(label + " not found")


def capture(name):
    result = tree(name)
    Path("smoke", name + ".png").write_bytes(subprocess.check_output(["adb", "exec-out", "screencap", "-p"], timeout=12))
    return result


def contains(root, expected):
    assert any(expected in node.get("text", "") for node in root.iter("node")), expected


def back():
    shell("input", "keyevent", "BACK")


def player():
    controls = tree("paused")
    for button, expected in [("Subtitles", "Secondary captions"), ("Audio tracks", "Audio delay"),
                             ("Picture and quality", "Automatic quality"), ("Playback speed", "1.25"),
                             ("Aspect ratio", "2.35:1"), ("More · Sleep timer", "Playback information")]:
        tap(controls, button)
        menu = capture("menu-" + button.split()[0])
        contains(menu, expected)
        if button == "Subtitles":
            tap(menu, "Size, style and timing")
            options = capture("caption-options")
            tap(options, next(n.get("text") for n in options.iter("node") if "Delay" in n.get("text", "")))
            timing = capture("timing")
            tap(timing, "+50 ms")
            contains(tree("later"), "Caption delay   +50 ms")
            tap(timing, "Reset")
            contains(tree("reset"), "Caption delay   0 ms")
            tap(timing, "−50 ms")
            contains(tree("earlier"), "Caption delay   -50 ms")
        if button == "Audio tracks":
            contains(menu, "Choose language")
            selected = next(n.get("text") for n in menu.iter("node")
                            if n.get("text", "").startswith("✓  ") and n.get("text", "").endswith("›"))
            tap(menu, selected)
            tracks = capture("audio-tracks")
            contains(tracks, "Change language")
            tap(tracks, next(n.get("text") for n in tracks.iter("node")
                             if "Embedded" in n.get("text", "") and n.get("text", "").startswith("✓  ")))
        else:
            back()
        controls = tree("after-touch")
        assert any(n.get("content-desc") == "Play" for n in controls.iter("node"))


def discover():
    root = tree("first-page")
    tap(root, "Popular films      ›")
    time.sleep(3)
    # A real second request is needed to reach item 99 in this catalog.
    for i in range(14):
        for step in range(3):
            shell("input", "keyevent", "DPAD_DOWN")
            time.sleep(.35)
        root = tree("catalog-" + str(i))
        visible = [n for n in root.iter("node") if re.match(r"^\d+ · ", n.get("content-desc", ""))]
        assert not any("Load more" in n.get("text", "") for n in root.iter("node"))
        focused = [n for n in visible if n.get("focused") == "true"]
        if focused:
            bounds = list(map(int, re.findall(r'\d+', focused[0].get("bounds"))))
            assert bounds[3]-bounds[1] >= 360, bounds
            n = int(focused[0].get("content-desc").split()[0])
            print("Focused and visible", n, bounds, flush=True)
            if n > 100:
                capture("deep-catalog")
                target = focused[0].get("content-desc")
                shell("input", "keyevent", "DPAD_CENTER")
                detail = capture("deep-detail")
                assert any(node.get("text") == "Play" and node.get("focused") == "true"
                           for node in detail.iter("node")), "Play was not focused on opening"
                back()
                restored = tree("deep-return")
                assert any(node.get("content-desc") == target and node.get("focused") == "true"
                           for node in restored.iter("node")), "Back lost the selected poster"
                print("Deep page reached and focus restored", n, flush=True)
                return
        if not visible and i > 2:
            capture("empty-catalog")
            break
    raise AssertionError("Continuous browsing stopped too soon")


if __name__ == "__main__":
    {"player": player, "discover": discover}[sys.argv[1]]()
