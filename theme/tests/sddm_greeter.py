#!/usr/bin/env python3
"""The SDDM theme of Qxd in a greeter of its own: what SDDM gives a theme
(sddm, userModel, sessionModel, keyboard, config) as Qt objects with SDDM's
names, roles and signals, Main.qml loaded the way SDDM loads it, and the
screen driven like a person would: typing the password, Enter, a wrong
password, the next user, the keyboard layout, the session list.

    sddm_greeter.py THEME_DIR SESSIONS_DIR OUT_DIR

SESSIONS_DIR holds the session files of the login screen (made by
profiles/mksessions.sh); their Name= lines are the session list. Writes
OUT_DIR/login.png (the screen as it opens), OUT_DIR/wrong.png (after a
wrong password) and OUT_DIR/sessions.png (the session list open); prints one "ok"/"FAIL" line for every check. Needs
PySide6 (Qt 6 with Qt Quick); run it under a display (xvfb-run).
"""
import configparser
import os
import sys

from PySide6.QtCore import (QAbstractListModel, QByteArray, QEvent, QLocale, QModelIndex, QObject, QPointF,
                            Qt, QTimer, QUrl, Property, Signal, Slot)
from PySide6.QtGui import QGuiApplication, QKeyEvent, QSurfaceFormat
from PySide6.QtQml import QQmlExpression, QQmlPropertyMap
from PySide6.QtQuick import QQuickItem, QQuickView
from PySide6.QtTest import QTest

THEME, SESSIONS, OUT = sys.argv[1:4]
results = []


def check(what, cond, detail=""):
    results.append(bool(cond))
    print(("  ok    " if cond else "  FAIL  ") + what + ("" if cond or not detail else f": {detail}"))


class ListModel(QAbstractListModel):
    """A list of dicts with SDDM's role names."""
    def __init__(self, roles, rows, last_index=0):
        super().__init__()
        self._roles = roles
        self._rows = rows
        self._last = last_index

    def rowCount(self, parent=QModelIndex()):
        return 0 if parent.isValid() else len(self._rows)

    def roleNames(self):
        return {Qt.UserRole + 1 + i: QByteArray(r.encode()) for i, r in enumerate(self._roles)}

    def data(self, index, role):
        if not index.isValid():
            return None
        i = role - Qt.UserRole - 1
        if 0 <= i < len(self._roles):
            return self._rows[index.row()].get(self._roles[i])
        return None

    def _count(self):
        return len(self._rows)

    def _last_index(self):
        return self._last

    count = Property(int, _count, constant=True)
    lastIndex = Property(int, _last_index, constant=True)


class Users(ListModel):
    def _last_user(self):
        return self._rows[self._last]["name"]
    lastUser = Property(str, _last_user, constant=True)


class Layout(QObject):
    def __init__(self, short, long):
        super().__init__()
        self._s, self._l = short, long

    shortName = Property(str, lambda self: self._s, constant=True)
    longName = Property(str, lambda self: self._l, constant=True)


class Keyboard(QObject):
    currentLayoutChanged = Signal()
    capsLockChanged = Signal()

    def __init__(self, layouts):
        super().__init__()
        self._layouts = layouts
        self._current = 0
        self._caps = False

    def _get_current(self):
        return self._current

    def _set_current(self, i):
        if i != self._current:
            self._current = i
            self.currentLayoutChanged.emit()

    def _get_caps(self):
        return self._caps

    def _set_caps(self, v):
        if v != self._caps:
            self._caps = v
            self.capsLockChanged.emit()

    layouts = Property("QVariantList", lambda self: self._layouts, constant=True)
    currentLayout = Property(int, _get_current, _set_current, notify=currentLayoutChanged)
    capsLock = Property(bool, _get_caps, _set_caps, notify=capsLockChanged)
    numLock = Property(bool, lambda self: False, constant=True)


class Sddm(QObject):
    """SDDM's GreeterProxy: login() is recorded, the power buttons too."""
    loginFailed = Signal()
    loginSucceeded = Signal()
    informationMessage = Signal(str)

    def __init__(self):
        super().__init__()
        self.logins = []
        self.power = []

    hostName = Property(str, lambda self: "qxd", constant=True)
    canPowerOff = Property(bool, lambda self: True, constant=True)
    canReboot = Property(bool, lambda self: True, constant=True)
    canSuspend = Property(bool, lambda self: True, constant=True)
    canHibernate = Property(bool, lambda self: False, constant=True)
    canHybridSleep = Property(bool, lambda self: False, constant=True)

    @Slot(str, str, int)
    def login(self, user, password, session):
        self.logins.append((user, password, session))

    @Slot()
    def powerOff(self):
        self.power.append("powerOff")

    @Slot()
    def reboot(self):
        self.power.append("reboot")

    @Slot()
    def suspend(self):
        self.power.append("suspend")


def sessions_from(d):
    rows = []
    for sub in ("wayland-sessions", "xsessions"):
        p = os.path.join(d, sub)
        for f in sorted(os.listdir(p)) if os.path.isdir(p) else []:
            c = configparser.ConfigParser(interpolation=None, strict=False)
            c.optionxform = str
            c.read(os.path.join(p, f))
            e = c["Desktop Entry"]
            rows.append({"file": f, "name": e["Name"], "exec": e["Exec"], "comment": e.get("Comment", ""),
                         "type": sub})
    return rows


def find(view, name):
    return view.rootObject().findChild(QQuickItem, name)


def text_of(view, name):
    o = view.rootObject().findChild(QObject, name)
    return o.property("text") if o is not None else None


def click(view, item):
    c = item.mapToScene(QPointF(item.width() / 2, item.height() / 2))
    QTest.mouseClick(view, Qt.LeftButton, Qt.NoModifier, c.toPoint())


def qml(view, obj, expr):
    """A QML expression with obj in scope (for what Python cannot hold)."""
    value, undefined = QQmlExpression(view.rootContext(), obj, expr).evaluate()
    return None if undefined else value


def type_text(view, text):
    """Keys as a keyboard sends them: a press and a release with the text."""
    for ch in text:
        for kind in (QEvent.KeyPress, QEvent.KeyRelease):
            QGuiApplication.sendEvent(view, QKeyEvent(kind, 0, Qt.NoModifier, ch))


def settle(app, ms=300):
    QTest.qWait(ms)
    app.processEvents()


def main():
    QLocale.setDefault(QLocale(QLocale.Russian, QLocale.Russia))
    # Xvfb has no vertical blank: a render thread waiting for one would wait
    # for ever. Frames are drawn in the main thread, without waiting.
    os.environ.setdefault("QSG_RENDER_LOOP", "basic")
    fmt = QSurfaceFormat.defaultFormat()
    fmt.setSwapInterval(0)
    QSurfaceFormat.setDefaultFormat(fmt)
    app = QGuiApplication(sys.argv[:1])
    view = QQuickView()
    view.setResizeMode(QQuickView.SizeRootObjectToView)

    order = ["plasma", "hyprland", "niri", "sway", "i3"]   # the desktop ISO's sessions
    rows = [r for r in sessions_from(SESSIONS) if r["file"].split(".")[0] in order]
    rows.sort(key=lambda r: order.index(r["file"].split(".")[0]))
    sessions = ListModel(["file", "name", "exec", "comment", "type"], rows, last_index=0)
    users = Users(["name", "realName", "homeDir", "icon", "needsPassword"], [
        {"name": "alex", "realName": "Алекс", "homeDir": "/home/alex", "icon": "/usr/share/sddm/faces/.face.icon",
         "needsPassword": True},
        {"name": "guest", "realName": "", "homeDir": "/home/guest", "icon": "", "needsPassword": True},
    ])
    kb = Keyboard([Layout("us", "English (US)"), Layout("ru", "Russian")])
    sddm = Sddm()
    config = QQmlPropertyMap(None)
    tc = configparser.ConfigParser(interpolation=None)
    tc.optionxform = str
    tc.read(os.path.join(THEME, "theme.conf"))
    for k, v in tc["General"].items():
        config.insert(k, v)

    ctx = view.rootContext()
    for name, obj in (("sddm", sddm), ("userModel", users), ("sessionModel", sessions),
                      ("keyboard", kb), ("config", config)):
        ctx.setContextProperty(name, obj)
    errors = []
    view.engine().warnings.connect(lambda ws: errors.extend(w.toString() for w in ws))
    view.setSource(QUrl.fromLocalFile(os.path.join(THEME, "Main.qml")))
    check("Main.qml loads (Qt Quick, no errors)", view.status() == QQuickView.Ready and view.rootObject() is not None,
          "; ".join(e.toString() for e in view.errors()))
    if view.rootObject() is None:
        return
    view.resize(1920, 1080)
    view.show()
    view.requestActivate()
    QTest.qWaitForWindowActive(view)
    settle(app, 1500)
    check("no QML warnings while it opens", not errors, "; ".join(errors[:3]))

    check("the host name on the card", text_of(view, "host") == "qxd", text_of(view, "host"))
    check("the last user first, by real name", text_of(view, "userName") == "Алекс", text_of(view, "userName"))
    s = view.rootObject().findChild(QObject, "session")
    check("the session list: Plasma, Hyprland, niri, sway, i3 (from the session files)",
          s is not None and s.property("count") == 5 and s.property("currentText") == rows[0]["name"],
          f"{s.property('count') if s else None} {s.property('currentText') if s else None}")
    check("the keyboard layout button shows US", text_of(view, "layoutText") == "US" and find(view, "layout").isVisible(),
          text_of(view, "layoutText"))
    check("Russian texts (the system language)", view.rootObject().property("ru") is True)
    view.grabWindow().save(os.path.join(OUT, "login.png"))

    # The password, as typed, and Enter: SDDM is asked to log in.
    pw = find(view, "password")
    check("the password field has the focus", pw is not None and pw.hasActiveFocus())
    type_text(view, "космос-42")
    QTest.keyClick(view, Qt.Key_Return)
    settle(app)
    check("Enter: sddm.login(user, password, session index)", sddm.logins == [("alex", "космос-42", 0)], sddm.logins)
    # SDDM says no: a message, the field selected for the next try.
    sddm.loginFailed.emit()
    settle(app, 700)
    msg = text_of(view, "message")
    check("a wrong password: the message in Russian", msg == "Неверный пароль, попробуйте ещё раз", msg)
    check("... and the password selected for typing again",
          pw.property("selectedText") == "космос-42" and pw.hasActiveFocus())
    view.grabWindow().save(os.path.join(OUT, "wrong.png"))

    # Another user and another session, then the login asks for those.
    click(view, find(view, "nextUser"))
    settle(app)
    check("the next user: guest (no real name: the login name)", text_of(view, "userName") == "guest",
          text_of(view, "userName"))
    check("... with an empty password field and no old message", pw.property("text") == "" and
          text_of(view, "message") == "", (pw.property("text"), text_of(view, "message")))
    # The session list, as a person uses it: open it, three down, Enter.
    click(view, find(view, "session"))
    settle(app, 500)
    check("the session list opens", qml(view, s, "popup.opened") is True)
    for _ in range(3):
        QTest.keyClick(view, Qt.Key_Down)
        settle(app, 120)
    view.grabWindow().save(os.path.join(OUT, "sessions.png"))
    QTest.keyClick(view, Qt.Key_Return)
    settle(app, 500)
    check("... and closes on Enter with sway chosen", s.property("currentText") == rows[3]["name"] and
          qml(view, s, "popup.opened") is False, s.property("currentText"))
    pw.setProperty("text", "")
    pw.forceActiveFocus()
    type_text(view, "pw")
    click(view, find(view, "login"))
    settle(app)
    check("the arrow button: sddm.login with the other user and sway", sddm.logins[-1] == ("guest", "pw", 3),
          sddm.logins[-1])
    sddm.loginSucceeded.emit()
    settle(app)

    click(view, find(view, "layout"))
    settle(app)
    check("the layout button: the next layout, RU", kb.property("currentLayout") == 1 and text_of(view, "layoutText") == "RU",
          text_of(view, "layoutText"))
    kb.setProperty("capsLock", True)
    settle(app)
    check("Caps Lock is reported", text_of(view, "message") == "Включён Caps Lock", text_of(view, "message"))
    click(view, find(view, "reboot"))
    settle(app)
    check("the reboot button: sddm.reboot()", sddm.power == ["reboot"], sddm.power)
    check("no QML warnings at all", not errors, "; ".join(errors[:3]))


if __name__ == "__main__":
    main()
    QTimer.singleShot(0, QGuiApplication.instance().quit)
    print(f"sddm theme: {results.count(True)} passed, {results.count(False)} failed")
    sys.exit(0 if results and all(results) else 1)
