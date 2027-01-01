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
                             ("Aspect ratio", "Stretch"), ("More · Sleep timer", "Playback information")]:
        tap(controls, button)
        menu = capture("menu-" + button.split()[0])
        contains(menu, expected)
        if button == "Subtitles":
            tap(menu, "Size, style and timing")
            contains(capture("caption-options"), "Delay")
        if button == "Audio tracks":
            tap(menu, next(n.get("text") for n in menu.iter("node") if "Embedded" in n.get("text", "")))
        else:
            back()
        controls = tree("after-touch")
        assert any(n.get("content-desc") == "Play" for n in controls.iter("node"))


def discover():
    root = tree("first-page")
    tap(root, "Popular films      ›")
    time.sleep(3)
    for i in range(10):
        shell("input", "keyevent", "KEYCODE_MOVE_END")
        shell("input", "swipe", 1660, 945, 1660, 140, 350)
        root = tree("catalog-" + str(i))
        text = " ".join(n.get("text", "") for n in root.iter("node"))
        span = re.search(r"(\d+)–(\d+) of (\d+)", text)
        if span and int(span.group(1)) > 49:
            capture("deep-catalog")
            print("Deep page reached", span.group(), flush=True)
            return
        if "Load more" in text:
            tap(root, "Load more  ›")
            time.sleep(2)
        elif "Next  ›" in text:
            tap(root, "Next  ›")
    raise AssertionError("Deep browsing stopped too soon")


if __name__ == "__main__":
    {"player": player, "discover": discover}[sys.argv[1]]()
