#!/usr/bin/env python3
"""Windows desktop backend for the explorer (tool/persona_audit/explorer.py --desktop <exe>):
the same screen dump as crawl.py gives for a phone, read through Windows UI Automation from the
Flutter window's semantics, plus clicks, typing and screenshots of that window only.

The app under test is a TEST COPY beside the real Anthorum: started with ANTHORUM_INSTANCE (own
single-instance lock, window title, keychain prefix, no login start; windows/runner/main.cpp,
packages/anthorum_ui/lib/secure_storage.dart), ANTHORUM_HOME (own app folder) and ANTHORUM_VAULT_DIR (the made-up seed
vault). Run without the launcher, so it never self-updates. Every click first checks that the
test copy's window is in front: the real app and other windows are never clicked.

Needs Windows and `pywinauto` (uv run --with pywinauto --with pillow). UIA is read in one cached
call per dump (FindAllBuildCache), about 0.1-0.3 s for a full screen.
"""
import ctypes, ctypes.wintypes as wt, os, re, subprocess, time
import xml.etree.ElementTree as ET
from pathlib import Path

PKG = "anthorum-test-copy"  # what dump() puts in `package` while the test copy is in front
INSTANCE = os.environ.get("ANTHORUM_INSTANCE", "fleet")

user32 = ctypes.windll.user32
try:  # clicks and UIA rectangles in the same physical pixels
    ctypes.windll.shcore.SetProcessDpiAwareness(2)
except (AttributeError, OSError):
    user32.SetProcessDPIAware()

# UIA ids (UIAutomationClient.h)
CT = {50000: "Button", 50002: "CheckBox", 50003: "ComboBox", 50004: "EditText", 50005: "Hyperlink",
      50006: "Image", 50007: "ListItem", 50008: "List", 50011: "MenuItem", 50013: "RadioButton",
      50014: "ScrollBar", 50015: "SeekBar", 50018: "TabWidget", 50019: "Tab", 50020: "TextView",
      50023: "ToolBar", 50024: "TreeItem", 50025: "Custom", 50026: "Group", 50030: "Document",
      50032: "Window", 50033: "Pane"}
PRESSABLE = {50000, 50002, 50003, 50005, 50007, 50011, 50013, 50019, 50024}
P_INVOKE, P_TOGGLE, P_SELECT, P_EXPAND = 30031, 30041, 30036, 30028
P_TOGGLE_STATE, P_SELECTED, P_VALUE = 30086, 30079, 30045


def _uia():
    from pywinauto.uia_defines import IUIA
    return IUIA()


def _pid_of(hwnd):
    pid = wt.DWORD()
    user32.GetWindowThreadProcessId(hwnd, ctypes.byref(pid))
    return pid.value


def _class(hwnd):
    buf = ctypes.create_unicode_buffer(256)
    user32.GetClassNameW(hwnd, buf, 256)
    return buf.value


def _rect(hwnd):
    r = wt.RECT()
    user32.GetWindowRect(hwnd, ctypes.byref(r))
    return r.left, r.top, r.right, r.bottom


class TestCopy:
    """One test copy of Anthorum: its own instance name, app folder and vault."""

    def __init__(self, exe, home, vault, size=(1280, 800), instance=INSTANCE, origin=(40, 40)):
        self.exe, self.size, self.origin, self.instance = exe, size, origin, instance
        self.env = dict(os.environ, ANTHORUM_INSTANCE=instance, ANTHORUM_HOME=home, ANTHORUM_VAULT_DIR=vault)
        self.env.pop("ANTHORUM_LAUNCHER", None)  # never the launcher: no self-update, no share-type registration
        self.proc, self.stopped = None, False

    def window(self):
        """The main window handle, or 0."""
        if self.proc is None or self.proc.poll() is not None:
            return 0
        found = []

        @ctypes.WINFUNCTYPE(wt.BOOL, wt.HWND, wt.LPARAM)
        def each(hwnd, _):
            if (_pid_of(hwnd) == self.proc.pid and _class(hwnd) == "FLUTTER_RUNNER_WIN32_WINDOW"
                    and user32.IsWindowVisible(hwnd)):
                found.append(hwnd)
            return True
        user32.EnumWindows(each, 0)
        return found[0] if found else 0

    def front(self):
        """PKG when this copy's window is in front; "native-dialog" for its own file picker or
        message box; else the process id of whatever is in front."""
        fg = user32.GetForegroundWindow()
        if self.proc is not None and fg and _pid_of(fg) == self.proc.pid:
            return PKG if _class(fg) == "FLUTTER_RUNNER_WIN32_WINDOW" else "native-dialog"
        return f"pid {_pid_of(fg)}" if fg else "?"

    def focus(self):
        """Bring this copy forward (Windows refuses SetForegroundWindow from a background process
        unless a key went by: pywinauto's set_focus does the usual Alt trick)."""
        hwnd = self.window()
        if not hwnd:
            return False
        if self.front() == PKG:
            return True
        try:
            from pywinauto.controls.hwndwrapper import HwndWrapper
            HwndWrapper(hwnd).set_focus()
        except Exception:  # noqa: BLE001
            user32.SetForegroundWindow(hwnd)
        time.sleep(0.2)
        return self.front() == PKG

    def dump(self, _retry=True):
        """The window's semantics as uiautomator-style XML: <hierarchy><node bounds= text=
        content-desc= class= clickable= enabled= checked= selected= package=/>...</hierarchy>,
        flat. Bounds are relative to the window, like a phone screen."""
        hwnd = self.window()
        if not hwnd:
            raise SystemExit("dump failed: no test-copy window")
        uia = _uia()
        cache = uia.iuia.CreateCacheRequest()
        for pid in (30001, 30003, 30005, 30010, 30012, 30022, P_INVOKE, P_TOGGLE, P_SELECT, P_EXPAND,
                    P_TOGGLE_STATE, P_SELECTED, P_VALUE):
            cache.AddProperty(pid)
        found = uia.iuia.ElementFromHandle(hwnd).FindAllBuildCache(4, uia.true_condition, cache)
        wx, wy, _, _ = _rect(hwnd)
        fg = self.front()
        root = ET.Element("hierarchy")
        for i in range(found.Length):
            el = found.GetElement(i)
            try:
                r = el.CachedBoundingRectangle
                ct = el.CachedControlType
                if el.CachedIsOffscreen or r.right <= r.left or r.bottom <= r.top:
                    continue
                prop = el.GetCachedPropertyValue
                press = bool(prop(P_INVOKE) or prop(P_TOGGLE) or prop(P_SELECT) or prop(P_EXPAND)) or ct in PRESSABLE
                value = prop(P_VALUE) if ct == 50004 else ""
                ET.SubElement(root, "node", {
                    "bounds": f"[{r.left - wx},{r.top - wy}][{r.right - wx},{r.bottom - wy}]",
                    "text": str(value or ""), "content-desc": el.CachedName or "",
                    "class": "desktop." + CT.get(ct, str(ct)),
                    "clickable": "true" if press else "false",
                    "long-clickable": "false",  # a right-click menu is not in the semantics
                    "enabled": "true" if el.CachedIsEnabled else "false",
                    "checked": "true" if prop(P_TOGGLE_STATE) == 1 else "false",
                    "selected": "true" if prop(P_SELECTED) else "false",
                    "package": fg, "resource-id": "", "scrollable": "false", "focused": "false"})
            except Exception:  # noqa: BLE001  an element that went away mid-dump
                continue
        if not len(root) and _retry:  # semantics not on yet (the first UIA call switches them on)
            time.sleep(0.5)
            return self.dump(_retry=False)
        return root

    def screenshot(self):
        """PNG of this copy's window only."""
        import io
        from PIL import ImageGrab
        img = ImageGrab.grab(bbox=_rect(self.window()), all_screens=True)
        buf = io.BytesIO()
        img.save(buf, "PNG")
        return buf.getvalue()

    def _abs(self, x, y):
        if not self.focus():
            raise SystemExit(f"REFUSED: front window is {self.front()}, not the test copy")
        wx, wy, _, _ = _rect(self.window())
        return wx + x, wy + y

    def tap(self, x, y):
        from pywinauto import mouse
        mouse.click(coords=self._abs(x, y))

    def right_click(self, x, y):
        from pywinauto import mouse
        mouse.right_click(coords=self._abs(x, y))

    def double_click(self, x, y):
        from pywinauto import mouse
        mouse.double_click(coords=self._abs(x, y))

    def type_text(self, text):
        from pywinauto import keyboard
        self._abs(0, 0)
        keyboard.send_keys("".join("{" + c + "}" if c in "{}+^%~()" else c for c in text),
                           with_spaces=True, pause=0.01)

    def key(self, keys):
        from pywinauto import keyboard
        self._abs(0, 0)
        keyboard.send_keys(keys)

    def back(self):
        """Escape: closes a dialog, menu, sheet or the native file picker; on a page the app's own
        Escape shortcut goes back. Another program in front: bring this copy back instead."""
        from pywinauto import keyboard
        f = self.front()
        if f == "native-dialog":
            keyboard.send_keys("{ESC}")
        elif f != PKG:
            self.focus()
        else:
            keyboard.send_keys("{ESC}")

    def launch(self):
        # a build without test-copy support would start as the real app (its keychain, its P2P key):
        # never start one. The runner reads ANTHORUM_INSTANCE, so the name is in the exe.
        if "ANTHORUM_INSTANCE".encode("utf-16-le") not in Path(self.exe).read_bytes():
            raise SystemExit(f"REFUSED: {self.exe} has no test-copy support (windows/runner/main.cpp "
                             "ANTHORUM_INSTANCE): build from main with flutter build windows")
        self.stopped = False
        self.proc = subprocess.Popen([self.exe], env=self.env, cwd=os.path.dirname(self.exe))
        for _ in range(40):
            time.sleep(0.5)
            hwnd = self.window()
            if hwnd:
                title = ctypes.create_unicode_buffer(128)
                user32.GetWindowTextW(hwnd, title, 128)
                if title.value != f"Anthorum {self.instance}":
                    # a build without ANTHORUM_INSTANCE support would share the real app's keychain
                    self.stop()
                    raise SystemExit(f"REFUSED: window title {title.value!r}: this build has no test-copy "
                                     "support (windows/runner/main.cpp ANTHORUM_INSTANCE); build from main")
                user32.MoveWindow(hwnd, self.origin[0], self.origin[1], self.size[0], self.size[1], True)
                self.focus()
                return
        raise SystemExit("the test copy opened no window in 20 s")

    def stop(self):
        self.stopped = True
        if self.proc is not None and self.proc.poll() is None:
            self.proc.terminate()  # only our own process: never the real app
            try:
                self.proc.wait(10)
            except subprocess.TimeoutExpired:
                self.proc.kill()

    def crash_lines(self):
        """The copy ended without being asked to."""
        if self.proc is not None and not self.stopped and self.proc.poll() is not None:
            return [f"FATAL: test copy {self.instance} exited with code {self.proc.returncode}"]
        return []

    def labels(self):
        """[(label, x, y, clickable, class)] of the screen, for scripted steps."""
        out = []
        for n in self.dump().iter("node"):
            x1, y1, x2, y2 = map(int, re.findall(r"-?\d+", n.get("bounds")))
            out.append(((n.get("content-desc") or n.get("text") or "").strip(), (x1 + x2) // 2,
                        (y1 + y2) // 2, n.get("clickable") == "true", n.get("class")))
        return out


_default = None  # the explorer's one copy (configure)


def configure(exe, home, vault, size=(1280, 800)):
    global _default
    _default = TestCopy(exe, home, vault, size)


def dump():
    return _default.dump()


def front():
    return _default.front()


def screenshot():
    return _default.screenshot()


def tap(x, y):
    _default.tap(x, y)


def right_click(x, y):
    _default.right_click(x, y)


def double_click(x, y):
    _default.double_click(x, y)


def type_text(text):
    _default.type_text(text)


def back():
    _default.back()


def launch():
    _default.launch()


def stop():
    _default.stop()


def crash_lines():
    return _default.crash_lines()
