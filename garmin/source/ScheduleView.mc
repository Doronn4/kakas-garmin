// The day's schedule, as one of the watch's own menus (a CustomMenu): the firmware scrolls it,
// with a finger or the buttons, and it stops on an event, like the watch's other menus. It
// opens on the event on now, or next; what is over is above it, dimmed (on a watch without UP
// and DOWN, at the end: see events()). A tap or START opens an event in full (SectionView).
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

// An event is [start, end, title, location, category]; the last two may be missing.
module Schedule {
    // Where the schedule opens: the event the home screen shows first, or the day's last one.
    function focus(ev as Array) as Number {
        var top = Store.current(ev, Store.nowMinutes());
        return top.size() > 0 ? top[0] : (ev.size() > 0 ? ev.size() - 1 : 0);
    }

    function place(e as Array) as String {
        return e.size() > 3 && e[3] instanceof String ? e[3] as String : "";
    }

    // "10:00 עד 11:30", or as much of it as there is.
    function times(e as Array) as String {
        var nb = (0xA0 as Number).toChar().toString();  // keeps "עד" with its time
        var s = e[0] instanceof String ? e[0] as String : "";
        if (e[1] instanceof String && (e[1] as String).length() > 0) {
            s += (s.length() > 0 ? " " : "") + "עד" + nb + e[1];
        }
        return s;
    }

    // The line under the name: the times, and the place if both fit in `width`. Once the event
    // is on, only its end matters.
    function when(dc as Dc, e as Array, on as Boolean, width as Number) as String {
        var s = on && Store.minutes(e[1]) >= 0 ? times(["", e[1]]) : times(e);
        var p = place(e);
        if (p.length() == 0) {
            return s;
        }
        var both = s.length() == 0 ? p : s + " · " + p;
        return s.length() == 0 || Rtl.split(dc, both, Ui.fs, width, 2).size() <= 1 ? both : s;
    }

    // "עוד 38 דק׳ לסיום", "מתחיל בעוד 12 דק׳"; "עכשיו" if it has no end; "" once over.
    function left(e as Array, now as Number) as String {
        var start = Store.minutes(e[0]);
        var end = Store.minutes(e[1]);
        if (start < 0 || Store.isOver(e, now)) {
            return "";
        }
        if (start > now) {
            return "מתחיל בעוד " + Ui.span(start - now);
        }
        return end < 0 ? "עכשיו" : "עוד " + Ui.span(end - now) + " לסיום";
    }

    // left(), ready to draw in `width`: without "לסיום" or "מתחיל" where that does not fit.
    function leftIn(dc as Dc, e as Array, now as Number, width as Number) as String {
        var s = left(e, now);
        if (Rtl.split(dc, s, Ui.fs, width, 2).size() > 1) {
            var tail = s.find(" לסיום");
            if (tail != null) {
                s = s.substring(0, tail as Number) as String;
            } else if (s.find("מתחיל ") == 0) {
                s = s.substring(6, s.length()) as String;
            }
        }
        return Rtl.fit(dc, s, Ui.fs, width);
    }
}

class ScheduleMenu extends WatchUi.CustomMenu {
    private var _count = 0;

    function initialize() {
        // Room for a name on two lines and the times under it.
        var h = Graphics.getFontHeight(Ui.fs) * 124 / 45;
        var ev = events();
        CustomMenu.initialize(h, Graphics.COLOR_BLACK, {
            :title => new MenuTitle(Ui.fl, heading()),
            :titleItemHeight => Ui.height * 110 / 454,
            :focus => Schedule.focus(ev)
        });
        add(ev);
    }

    private function events() as Array {
        var ev = Store.events(Saved.summary());
        var keys = System.getDeviceSettings().inputButtons;
        if (!Ui.live() || (keys & System.BUTTON_INPUT_UP) != 0) {
            return ev;
        }
        // A menu on a watch without UP and DOWN (Venu, vivoactive) always opens at its top,
        // whatever its focus: there, what is over goes to the end.
        var now = Store.nowMinutes();
        var out = [];
        var over = [];
        for (var i = 0; i < ev.size(); i++) {
            if (Store.isOver(ev[i] as Array, now)) {
                over.add(ev[i]);
            } else {
                out.add(ev[i]);
            }
        }
        out.addAll(over);
        return out;
    }

    private function heading() as String {
        var sum = Saved.summary();
        return sum != null && !Store.today().equals(sum.get("day")) ? "לו\"ז (לא עדכני)" : "היום";
    }

    private function add(ev as Array) as Void {
        for (var i = 0; i < ev.size(); i++) {
            addItem(new EventItem(ev[i] as Array));
        }
        _count = ev.size();
        if (_count == 0) {
            addItem(new EventItem(null));
            _count = 1;
        }
    }

    // A new summary came while the menu is open.
    function fill() as Void {
        var ev = events();
        setTitle(new MenuTitle(Ui.fl, heading()));
        if (ev.size() == _count) {
            // As many events as before: the menu stays where it was scrolled to.
            for (var i = 0; i < _count; i++) {
                (getItem(i) as EventItem).set(ev[i] as Array);
            }
            return;
        }
        for (var i = _count - 1; i >= 0; i--) {
            deleteItem(i);
        }
        add(ev);
        setFocus(Schedule.focus(ev));
    }
}

// The menu draws its items again on every step of a scroll, so an item keeps its lines ready
// to draw and works them out again only when the minute, the data or its width changes.
class EventItem extends WatchUi.CustomMenuItem {
    private var _e;     // null: "no events today"
    private var _minute = -1;
    private var _version = -1;
    private var _width = 0;
    private var _name as Array<String> = [] as Array<String>;
    private var _two = "";
    private var _three = "";
    private var _over = false;
    private var _on = false;
    private var _bx = 0;            // the stripe's left edge
    private var _row = 0;

    function initialize(e as Array?) {
        CustomMenuItem.initialize(null, {});
        _e = e;
    }

    function set(e as Array) as Void {
        _e = e;
        _minute = -1;
    }

    function event() as Array? {
        return _e;
    }

    private function layout(dc as Dc, w as Number, now as Number) as Void {
        var e = _e as Array;
        var live = Ui.live();
        _minute = now;
        _version = Ui.version;
        _width = w;
        _over = live && Store.isOver(e, now);
        _on = live && Store.isNow(e, now);
        // The item reaches the screen's right edge, but not its left one; the text stays where
        // the round edge does not hide it in the items over and under the middle.
        var sw = Ui.width;
        var edge = Ui.rect ? sw * 5 / 100 : sw * 17 / 100;
        _bx = w - edge - sw * 7 / 454;
        _row = dc.getFontHeight(Ui.fs) * 36 / 45;
        var tw = _bx - sw * 12 / 454 - (w - sw + edge > 8 ? w - sw + edge : 8);
        _name = Rtl.few(dc, e[2] as String, Ui.fs, tw, 2);
        // The third line, unless a long name needs it: how long is left, or the place.
        var two = Schedule.when(dc, e, _on, tw);
        var three = "";
        if (_name.size() == 1) {
            three = _on ? Schedule.leftIn(dc, e, now, tw) : Schedule.place(e);
            if (!_on) {
                // Not if it is on the second line already.
                three = two.find(three) != null ? "" : Rtl.fit(dc, three, Ui.fs, tw);
            }
        }
        _two = Rtl.fit(dc, two, Ui.fs, tw);
        _three = three;
    }

    function draw(dc as Dc) as Void {
        Ui.smooth(dc);
        var w = dc.getWidth();
        var h = dc.getHeight();
        if (_e == null) {
            dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
            dc.drawText(w / 2, h / 2, Ui.fs, Rtl.line("אין אירועים היום"), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            return;
        }
        var now = Store.nowMinutes();
        if (now != _minute || _version != Ui.version || w != _width) {
            layout(dc, w, now);
        }
        // A stripe at the right: green on what is on now, blue on what is to come, grey on what
        // is over.
        var bw = Ui.width * 7 / 454;
        // In its kind's colour, if the server said what it is.
        var kind = (_e as Array).size() > 4 ? Ui.kindColor(_e as Array) : (_on ? Ui.NOW : Ui.ACCENT);
        dc.setColor(_over ? Graphics.COLOR_DK_GRAY : kind, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(_bx, h / 7, bw, h - 2 * (h / 7), bw / 2);

        var tr = _bx - Ui.width * 12 / 454;
        var just = Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER;
        var y = (h - (_name.size() + (_three.length() > 0 ? 2 : 1)) * _row) / 2 + _row / 2;
        dc.setColor(_over ? Palette.DIM : Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        for (var i = 0; i < _name.size(); i++) {
            dc.drawText(tr, y, Ui.fs, _name[i], just);
            y += _row;
        }
        dc.setColor(_over ? Palette.DIM : Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(tr, y, Ui.fs, _two, just);
        if (_three.length() > 0) {
            if (_on) {
                dc.setColor(Ui.NOW, Graphics.COLOR_TRANSPARENT);
            }
            dc.drawText(tr, y + _row, Ui.fs, _three, just);
        }
    }
}

class ScheduleDelegate extends WatchUi.Menu2InputDelegate {
    private var _main as MainView;

    function initialize(main as MainView) {
        Menu2InputDelegate.initialize();
        _main = main;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var e = (item as EventItem).event();
        if (e != null) {
            var v = new SectionView(0, e);
            WatchUi.pushView(v, new SectionDelegate(v, _main, 2), WatchUi.SLIDE_LEFT);
        }
    }
}
