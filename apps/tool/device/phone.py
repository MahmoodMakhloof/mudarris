"""A virtual Android phone, used the way a person uses it: by what is written on the screen. No library, only adb and the
accessibility tree, which is also what a screen reader gets: a button this cannot find is one a blind user cannot find either.
"""
import functools
import os
import re
import subprocess
import time
import xml.etree.ElementTree as ET


class Lost(Exception):
    """What was looked for did not appear."""


class Node:
    def __init__(self, e):
        self.text = "\n".join(t for t in (e.get("content-desc"), e.get("text"), e.get("hint")) if t)
        self.box = tuple(int(n) for n in re.findall(r"-?\d+", e.get("bounds", "[0,0][0,0]")))
        self.kind = e.get("class", "").rsplit(".", 1)[-1]
        self.package = e.get("package", "")
        self.enabled = e.get("enabled") == "true"
        self.checked = e.get("checked") == "true"
        self.clickable = e.get("clickable") == "true"

    @property
    def center(self):
        x0, y0, x1, y1 = self.box
        return (x0 + x1) // 2, (y0 + y1) // 2

    @property
    def size(self):
        x0, y0, x1, y1 = self.box
        return (x1 - x0) * (y1 - y0)

    def __repr__(self):
        return f"{self.kind} {self.box} {self.text!r}{'' if self.enabled else ' (off)'}"


class Phone:
    def __init__(self, shots, patience=1.0):
        self.shots = shots
        # Everything takes longer on a phone without a processor of its own.
        self.patience = patience
        self.count = 0
        os.makedirs(shots, exist_ok=True)

    # ---- adb

    def adb(self, *args, check=True, binary=False, timeout=300):
        r = subprocess.run(["adb", *args], capture_output=True, timeout=timeout * self.patience)
        if check and r.returncode != 0:
            raise RuntimeError(f"adb {' '.join(args)}: {(r.stderr or r.stdout).decode(errors='replace').strip()}")
        return r.stdout if binary else r.stdout.decode(errors="replace").replace("\r\n", "\n")

    def shell(self, command, check=True):
        return self.adb("shell", command, check=check).strip()

    def root(self):
        """The shell as root. adb starts again for it, and for a moment there is no phone."""
        for _ in range(30):
            if self.adb("shell", "id -u", check=False).strip() == "0":
                return
            self.adb("root", check=False)
            time.sleep(2)
        raise RuntimeError("this phone gives no root")

    # ---- the screen

    def nodes(self):
        for _ in range(8):
            out = self.adb("exec-out", "uiautomator", "dump", "/dev/tty", check=False)
            start, end = out.find("<?xml"), out.rfind("</hierarchy>")
            if start >= 0 and end > start:
                return [n for n in map(Node, ET.fromstring(out[start : end + 12]).iter("node")) if n.size > 0]
            time.sleep(1)
        raise Lost("the phone does not say what is on its screen")

    def look(self, text, exact=False, kind=None, nth=None):
        """The smallest thing on the screen that says [text], or the [nth] one from the top (-1: the lowest)."""
        found = [
            n
            for n in self.nodes()
            if (text in n.text.split("\n") if exact else text in n.text) and (kind is None or n.kind == kind)
        ]
        if nth is None:
            return min(found, key=lambda n: n.size, default=None)
        found.sort(key=lambda n: (n.box[1], n.box[0]))
        return found[nth] if -len(found) <= nth < len(found) else None

    def see(self, text, within=60, **how):
        end = time.time() + within * self.patience
        while True:
            n = self.look(text, **how)
            if n:
                return n
            if time.time() > end:
                self.shot("lost")
                raise Lost(f"«{text}» is not on the screen, which says: {[n.text for n in self.nodes() if n.text]}")
            time.sleep(0.5)

    def gone(self, text, within=60):
        end = time.time() + within * self.patience
        while self.look(text):
            if time.time() > end:
                self.shot("still-there")
                raise Lost(f"«{text}» is still on the screen")
            time.sleep(0.5)

    def press(self, node):
        x, y = node.center
        self.shell(f"input tap {x} {y}")

    def tap(self, text, within=60, **how):
        self.see(text, within, **how)
        self.settle()  # What is still sliding in is not where it will be.
        n = self.see(text, within, **how)
        self.press(n)
        return n

    def reach(self, text, times=8, within=0, **how):
        """[text], further down the page if need be, and again from its top until [within] seconds have passed."""
        end = time.time() + within * self.patience
        self.settle()
        while True:
            for _ in range(times):
                n = self.look(text, **how)
                if n and self.on_page(n):
                    return n
                self.swipe_up()
            if time.time() > end:
                break
            for _ in range(times):
                self.swipe_down()
        self.shot("lost")
        raise Lost(f"«{text}» is nowhere on the page, which ends with: {[n.text for n in self.nodes() if n.text][-8:]}")

    def swipe_up(self):
        w, h = self.screen
        self.shell(f"input swipe {w // 2} {h * 7 // 10} {w // 2} {h * 3 // 10} 400")
        time.sleep(0.6)

    def swipe_down(self):
        w, h = self.screen
        self.shell(f"input swipe {w // 2} {h * 4 // 10} {w // 2} {h * 8 // 10} 200")
        time.sleep(0.3)

    def on_page(self, n):
        """Not half behind the edge of the screen, where a tap would hit something else."""
        h = self.screen[1]
        return n.box[1] >= 0 and n.center[1] < h * 97 // 100

    @functools.cached_property
    def screen(self):
        w, h = re.findall(r"(\d+)x(\d+)", self.shell("wm size"))[-1]
        return int(w), int(h)

    def settle(self):
        """Until two looks in a row show the same, the figures of a clock aside."""
        before = None
        for _ in range(20):
            now = [(re.sub(r"\d", "", n.text), n.box) for n in self.nodes()]
            if now == before:
                return
            before = now

    def fields(self):
        return sorted((n for n in self.nodes() if n.kind == "EditText"), key=lambda n: (n.box[1], -n.box[0]))

    def write(self, box, value):
        """In the [box]th box from the top of the screen. An Android before 9 does not say what a box is for, so they are
        counted; adb types what an English keyboard has, so no Arabic.
        """
        boxes = self.fields()
        if not -len(boxes) <= box < len(boxes):
            self.shot("no-such-box")
            raise Lost(f"there are {len(boxes)} boxes on the screen, not {box + 1}")
        self.press(boxes[box])
        time.sleep(0.5)
        self.shell("input text '" + value.replace(" ", "%s") + "'")
        self.hide_keyboard()
        self.settle()

    def hide_keyboard(self):
        if "mInputShown=true" in self.shell("dumpsys input_method"):
            self.back()

    def key(self, name):
        self.shell(f"input keyevent KEYCODE_{name}")

    def back(self):
        self.key("BACK")
        time.sleep(0.5)

    def shot(self, name):
        self.count += 1
        path = os.path.join(self.shots, f"{self.count:02d}-{name}.png")
        with open(path, "wb") as f:
            f.write(self.adb("exec-out", "screencap", "-p", binary=True))
        return path

    # ---- apps and network

    def install(self, apk):
        """Now and then a phone takes the file and never answers. The next try goes through."""
        for left in (2, 1, 0):
            try:
                return self.adb("install", "-r", "-g", apk, timeout=120)
            except subprocess.TimeoutExpired:
                if not left:
                    raise
                print(f"  no answer to {os.path.basename(apk)}, once more", flush=True)
                self.adb("kill-server", check=False)
                self.adb("wait-for-device")

    def open(self, package):
        self.shell(f"monkey -p {package} -c android.intent.category.LAUNCHER 1")

    def close(self, package):
        self.shell(f"am force-stop {package}")

    def network(self, on):
        """Airplane mode as far as an app can tell, on every Android."""
        for radio in ("wifi", "data"):
            self.shell(f"svc {radio} {'enable' if on else 'disable'}")
