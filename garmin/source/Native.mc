// The home screen, menus and timeline in the watch's own look: its fonts and Menu2, which the
// firmware draws, instead of cards and menus laid out here letter by letter. For the
// Venu 2, which is slow at that (monkey.jungle), when its system font has Hebrew: that
// depends on the watch's firmware, so Look checks it on the watch.
// The data, the pairing and the network calls are MainView's.
import Toybox.Application;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.Time.Gregorian;
import Toybox.Timer;
import Toybox.WatchUi;

// Picks the look. monkey.jungle keeps one of the two versions (excludeAnnotations).
(:cards)
module Look {
    function start() as [Views, InputDelegates] {
        var view = new MainView();
        return [view, new MainDelegate(view)];
    }
}

(:native)
module Look {
    function start() as [Views, InputDelegates] {
        var heb = hebrew();
        Application.Storage.setValue("sysHeb", heb);   // for the alerts' text (Alerts.mc)
        if (!heb) {
            var cards = new MainView();
            return [cards, new MainDelegate(cards)];
        }
        var view = new NativeView();
        return [view, new NativeDelegate(view)];
    }

    // Whether the system font has Hebrew. A font without it draws nothing, or the same box for
    // every letter: then a wide letter is no wider than a narrow one.
    function hebrew() as Boolean {
        var bmp = Graphics.createBufferedBitmap({ :width => 8, :height => 8 }).get();
        if (!(bmp instanceof Graphics.BufferedBitmap)) {
            return false;
        }
        var dc = bmp.getDc();
        return dc.getTextWidthInPixels("ששש", Graphics.FONT_XTINY) > dc.getTextWidthInPixels("ווו", Graphics.FONT_XTINY);
    }
}

// Now, next with a countdown, and what is open. The ring is how far into the event now we are.
(:native)
class NativeView extends MainView {
    private var _tick = null;

    function initialize() {
        MainView.initialize();
    }

    function onShow() as Void {
        MainView.onShow();
        // Keeps the countdown and the ring right while the screen is on.
        var t = new Timer.Timer();
        t.start(method(:onTick), 20000, true);
        _tick = t;
    }

    function onHide() as Void {
        if (_tick != null) {
            (_tick as Timer.Timer).stop();
            _tick = null;
        }
        MainView.onHide();
    }

    function onTick() as Void {
        WatchUi.requestUpdate();
    }

    function pairing() as Boolean {
        return _pair != null;
    }

    protected function drawHome(dc as Dc) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var cx = w / 2;
        var c = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;
        var sum = Ui.summary();
        if (sum == null) {
            if (_status != null) {
                area(dc, _status as String, Graphics.FONT_TINY, h / 2, w * 80 / 100, h * 60 / 100, Graphics.COLOR_LT_GRAY);
            }
            return;
        }
        ring(dc, sum);
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 10 / 100, Graphics.FONT_XTINY, dayName(), c);

        if (!Store.today().equals(sum.get("day"))) {
            area(dc, "ממתין לעדכון של היום…", Graphics.FONT_SMALL, h / 2, w * 80 / 100, h * 30 / 100, Graphics.COLOR_WHITE);
        } else {
            events(dc, sum);
        }

        var open = Store.num(sum, "inq") + Store.num(sum, "lt") + Store.num(sum, "dt") + Store.num(sum, "mb") + Store.num(sum, "pl") + Store.num(sum, "fm");
        dc.setColor(open > 0 ? Ui.WARN : Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, h * 79 / 100, Graphics.FONT_XTINY, open > 0 ? open + " לטיפול" : "אין משהו פתוח", c);

        // Refreshing, a problem, or old data. Nothing when all is well.
        var st = null;
        if (_busy) {
            st = "מרענן…";
        } else if (_status != null) {
            st = "העדכון נכשל";
        } else if (Store.old(sum)) {
            st = "עודכן " + sum.get("upd");
        }
        if (st != null) {
            dc.setColor(_busy ? Graphics.COLOR_LT_GRAY : Ui.WARN, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, h * 88 / 100, Graphics.FONT_XTINY, st, c);
        }
    }

    private function events(dc as Dc, sum as Dictionary) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var c = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;
        var now = Store.nowMinutes();
        var skip = Store.skipOn();
        var ev = Store.list(sum, "ev");
        var cur = null;
        var filling = null;
        var next = null;
        for (var i = 0; i < ev.size() && next == null; i++) {
            var e = ev[i] as Array;
            var s = Store.minutes(e[0]);
            var f = skip && Store.filler(e);
            if (s >= 0 && s <= now && now < Store.minutes(e[1])) {
                if (f) {
                    filling = e;
                } else {
                    cur = e;
                }
            } else if (s > now && !f) {
                next = e;
            }
        }
        if (cur == null) {
            cur = filling;
        }
        var wait = 0;
        var tomorrow = false;
        if (next != null) {
            wait = Store.minutes((next as Array)[0]) - now;
        } else {
            next = Store.firstReal(Store.list(sum, "ev2"), skip);
            if (next != null) {
                tomorrow = true;
                wait = 24 * 60 - now + Store.minutes((next as Array)[0]);
            }
        }

        if (cur != null) {
            var e = cur as Array;
            dc.setColor(Ui.kindColor(e), Graphics.COLOR_TRANSPARENT);
            dc.drawText(w / 2, h * 19 / 100, Graphics.FONT_XTINY, "עכשיו · עד " + e[1], c);
            area(dc, e[2] as String, Graphics.FONT_XTINY, h * 27 / 100, w * 74 / 100, h * 9 / 100, Graphics.COLOR_WHITE);
        }
        if (next == null) {
            area(dc, "אין עוד אירועים", Graphics.FONT_SMALL, h / 2, w * 80 / 100, h * 20 / 100, Graphics.COLOR_WHITE);
            return;
        }
        var n = next as Array;
        dc.setColor(Ui.kindColor(n), Graphics.COLOR_TRANSPARENT);
        dc.drawText(w / 2, h * 36 / 100, Graphics.FONT_SMALL, (tomorrow ? "מחר · " : "הבא · ") + n[0], c);
        area(dc, n[2] as String, Graphics.FONT_TINY, h * 53 / 100, w * 84 / 100, h * 22 / 100, Graphics.COLOR_WHITE);
        dc.setColor(0xFFB020, Graphics.COLOR_TRANSPARENT);
        dc.drawText(w / 2, h * 69 / 100, Graphics.FONT_TINY,
            wait < 60 ? "בעוד " + wait + " דק׳" : "בעוד " + (wait / 60) + ":" + (wait % 60).format("%02d") + " שע׳", c);
    }

    // Text wrapped by the firmware into a box centred at `y`.
    private function area(dc as Dc, s as String, font as FontDefinition, y as Number, bw as Number, bh as Number, color as Number) as Void {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawText(dc.getWidth() / 2, y, font, NativeText.fit(s, font, bw, bh), Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    private function dayName() as String {
        var i = Gregorian.info(Time.now(), Time.FORMAT_SHORT);
        var names = ["יום א׳", "יום ב׳", "יום ג׳", "יום ד׳", "יום ה׳", "יום ו׳", "שבת"];
        return names[(i.day_of_week as Number) - 1] + " · " + i.day + "." + (i.month as Number);
    }
}

(:native)
module NativeText {
    // `s` cut and wrapped to a box, with an ellipsis if it does not fit.
    function fit(s as String, font as FontDefinition, w as Number, h as Number) as String {
        var t = Graphics.fitTextToArea(s, font, w, h, true);
        return t != null ? t : "";
    }
}

(:native)
class NativeDelegate extends WatchUi.BehaviorDelegate {
    private var _view as NativeView;

    function initialize(view as NativeView) {
        BehaviorDelegate.initialize();
        _view = view;
    }

    // A tap or the top button: the menu. While pairing, sends the link again.
    function onSelect() as Boolean {
        if (_view.pairing()) {
            _view.sendLink();
        } else {
            NativeMenus.main(_view);
        }
        return true;
    }

    function onMenu() as Boolean {
        return onSelect();
    }

    // A swipe up: the timeline.
    function onNextPage() as Boolean {
        if (_view.ready()) {
            NativeMenus.timeline();
        }
        return true;
    }
}

(:native)
module NativeMenus {
    function main(view as NativeView) as Void {
        var sum = Ui.summary();
        var menu = new WatchUi.Menu2({ :title => "קקסיה" });
        if (sum != null) {
            menu.addItem(new WatchUi.MenuItem("ציר זמן", "היום ומחר, לפי שעות", :timeline, null));
            menu.addItem(new WatchUi.MenuItem("לו״ז היום", null, :today, null));
            menu.addItem(new WatchUi.MenuItem("לו״ז מחר", null, :tomorrow, null));
            menu.addItem(new WatchUi.MenuItem("לטיפול", Store.counts(sum), :open, null));
            menu.addItem(new WatchUi.MenuItem("הודעות", Store.list(sum, "msg").size() + " אחרונות", :messages, null));
        }
        menu.addItem(new WatchUi.MenuItem("הגדרות", "התראות, הפסקות ותדריך", :prefs, null));
        var upd = sum == null ? null : sum.get("upd");
        menu.addItem(new WatchUi.MenuItem("רענון", upd instanceof String ? "עודכן " + upd : null, :refresh, null));
        if (!Mode.DIRECT && Store.linked()) {
            // The direct build has no pairing to undo: its login is built in.
            menu.addItem(new WatchUi.MenuItem("ניתוק השעון", null, :unpair, null));
        }
        WatchUi.pushView(menu, new NativeMenuDelegate(view), WatchUi.SLIDE_UP);
    }

    function timeline() as Void {
        var v = new NativeTimeline();
        WatchUi.pushView(v, new TimelineDelegate(v), WatchUi.SLIDE_UP);
    }

    // A day's events, opened on the one now or next.
    function day(today as Boolean) as Void {
        var sum = Ui.summary();
        var live = sum != null && Store.today().equals(sum.get("day"));
        var ev = live ? Store.list(sum, today ? "ev" : "ev2") : [];
        var menu = new WatchUi.Menu2({ :title => today ? "היום" : "מחר" });
        if (ev.size() == 0) {
            menu.addItem(new WatchUi.MenuItem(!live ? "ממתין לעדכון של היום" : (today ? "אין אירועים היום" : "אין עדיין לו״ז למחר"), null, :none, null));
        }
        var now = Store.nowMinutes();
        var focus = -1;
        for (var i = 0; i < ev.size(); i++) {
            var e = ev[i] as Array;
            var sub = "" + e[0];
            if ((e[1] as String).length() > 0) {
                sub += "-" + e[1];
            }
            if (e.size() > 3 && e[3] instanceof String && (e[3] as String).length() > 0) {
                sub += " · " + e[3];
            }
            menu.addItem(new WatchUi.IconMenuItem(e[2] as String, sub, i, new NativeDot(Ui.kindColor(e)), null));
            if (today && focus < 0 && !Store.isOver(e, now)) {
                focus = i;
            }
        }
        if (focus > 0) {
            menu.setFocus(focus);
        }
        WatchUi.pushView(menu, new NativeListDelegate(null), WatchUi.SLIDE_LEFT);
    }

    // Everything waiting for the user, each with what it is under it.
    function open() as Void {
        var sum = Ui.summary();
        var menu = new WatchUi.Menu2({ :title => "לטיפול" });
        var n = 0;
        var inq = Store.num(sum, "inq");
        if (inq > 0) {
            menu.addItem(new WatchUi.IconMenuItem("פניות שלא נקראו", inq.toString(), :none, new NativeDot(Ui.ACCENT), null));
            n++;
        }
        // [count, list, what it is, colour]. A list row is a title, or [date, ..., title].
        var kinds = [
            ["dt", "dtl", "הגשה", 0xFF6B6B],
            ["lt", "ltl", "משימת לוגיסטיקה", 0xFFB020],
            ["mb", "mbl", "משוב", 0xF97316],
            ["fm", "fml", "טופס", 0x3B82F6],
            ["pl", "pll", "סקר", 0xA855F7]
        ];
        for (var i = 0; i < kinds.size(); i++) {
            var k = kinds[i] as Array;
            var rows = Store.list(sum, k[1] as String);
            for (var j = 0; j < rows.size(); j++) {
                var title = rows[j];
                var sub = k[2] as String;
                if (title instanceof Array) {
                    var date = title[0];
                    if (date instanceof String && date.length() > 0) {
                        sub += " · " + date;
                    }
                    title = title[title.size() - 1];
                }
                menu.addItem(new WatchUi.IconMenuItem(title as String, sub, :none, new NativeDot(k[3] as Number), null));
                n++;
            }
            // The lists are cut short: say how many more there are.
            var more = Store.num(sum, k[0] as String) - rows.size();
            if (more > 0) {
                menu.addItem(new WatchUi.IconMenuItem("ועוד " + more, k[2] as String, :none, new NativeDot(k[3] as Number), null));
                n++;
            }
        }
        if (n == 0) {
            menu.addItem(new WatchUi.MenuItem("אין משהו פתוח", null, :none, null));
        }
        WatchUi.pushView(menu, new NativeListDelegate(null), WatchUi.SLIDE_LEFT);
    }

    function messages() as Void {
        var msgs = Store.list(Ui.summary(), "msg");
        var menu = new WatchUi.Menu2({ :title => "הודעות" });
        if (msgs.size() == 0) {
            menu.addItem(new WatchUi.MenuItem("אין הודעות", null, :none, null));
        }
        for (var i = 0; i < msgs.size(); i++) {
            var m = msgs[i] as Array;
            var t = m[0] as String;
            // Some messages have no title: the text itself is the item then.
            menu.addItem(t.length() > 0 ? new WatchUi.MenuItem(t, m[1] as String, i, null) : new WatchUi.MenuItem(m[1] as String, null, i, null));
        }
        WatchUi.pushView(menu, new NativeListDelegate(msgs), WatchUi.SLIDE_LEFT);
    }

    function leadText() as String {
        var l = Store.alertLead();
        return l == 0 ? "כבויה" : l + " דק׳ לפני";
    }

    function prefs() as Void {
        var menu = new WatchUi.Menu2({ :title => "הגדרות" });
        menu.addItem(new WatchUi.MenuItem("התראה לפני אירוע", leadText(), :alert, null));
        menu.addItem(new WatchUi.ToggleMenuItem("דילוג על הפסקות", "וגם ארוחות ותפילות", :skip, Store.skipOn(), null));
        menu.addItem(new WatchUi.ToggleMenuItem("תדריך בוקר", "לפני האירוע הראשון", :brief, Store.briefOn(), null));
        WatchUi.pushView(menu, new NativePrefsDelegate(), WatchUi.SLIDE_LEFT);
    }
}

// A coloured dot as a menu item's icon: the event's kind, or what is open.
(:native)
class NativeDot extends WatchUi.Drawable {
    private var _color as Number;

    function initialize(color as Number) {
        Drawable.initialize({ :width => 16, :height => 16 });
        _color = color;
    }

    function draw(dc as Dc) as Void {
        dc.setColor(_color, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(dc.getWidth() / 2, dc.getHeight() / 2, 7);
    }
}

(:native)
class NativeMenuDelegate extends WatchUi.Menu2InputDelegate {
    private var _view as NativeView;

    function initialize(view as NativeView) {
        Menu2InputDelegate.initialize();
        _view = view;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :timeline) {
            NativeMenus.timeline();
        } else if (id == :today || id == :tomorrow) {
            NativeMenus.day(id == :today);
        } else if (id == :open) {
            NativeMenus.open();
        } else if (id == :messages) {
            NativeMenus.messages();
        } else if (id == :prefs) {
            NativeMenus.prefs();
        } else if (id == :refresh) {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            _view.refresh();
        } else if (id == :unpair) {
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            WatchUi.pushView(new WatchUi.Confirmation("לנתק את השעון?"), new NativeUnpairDelegate(_view), WatchUi.SLIDE_LEFT);
        }
    }
}

(:native)
class NativeUnpairDelegate extends WatchUi.ConfirmationDelegate {
    private var _view as NativeView;

    function initialize(view as NativeView) {
        ConfirmationDelegate.initialize();
        _view = view;
    }

    function onResponse(answer as WatchUi.Confirm) as Boolean {
        if (answer == WatchUi.CONFIRM_YES) {
            _view.unpair();
        }
        return true;
    }
}

// The lists: only a message opens, in full.
(:native)
class NativeListDelegate extends WatchUi.Menu2InputDelegate {
    private var _msgs as Array?;

    function initialize(msgs as Array?) {
        Menu2InputDelegate.initialize();
        _msgs = msgs;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var i = item.getId();
        if (_msgs != null && i instanceof Number) {
            var m = (_msgs as Array)[i] as Array;
            WatchUi.pushView(new NativeMessage(m[0] as String, m[1] as String), new WatchUi.BehaviorDelegate(), WatchUi.SLIDE_LEFT);
        }
    }
}

(:native)
class NativePrefsDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() {
        Menu2InputDelegate.initialize();
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :alert) {
            var l = Store.alertLead();
            Application.Storage.setValue("sAlert", l == 0 ? 5 : (l == 5 ? 10 : (l == 10 ? 15 : 0)));
            item.setSubLabel(NativeMenus.leadText());
        } else if (item instanceof WatchUi.ToggleMenuItem) {
            Application.Storage.setValue(id == :skip ? "sSkip" : "sBrief", item.isEnabled());
        }
        Alerts.scheduleNext();
        WatchUi.requestUpdate();
    }
}

// One message in full. The server cuts it to 160 characters, which fit one screen.
(:native)
class NativeMessage extends WatchUi.View {
    private var _title as String;
    private var _text as String;

    function initialize(title as String, text as String) {
        View.initialize();
        _title = title;
        _text = text;
    }

    function onUpdate(dc as Dc) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var c = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;
        dc.setColor(Ui.ACCENT, Graphics.COLOR_BLACK);
        dc.clear();
        dc.drawText(w / 2, h * 17 / 100, Graphics.FONT_XTINY, NativeText.fit(_title, Graphics.FONT_XTINY, w * 66 / 100, h * 18 / 100), c);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(w / 2, h * 57 / 100, Graphics.FONT_XTINY, NativeText.fit(_text, Graphics.FONT_XTINY, w * 80 / 100, h * 60 / 100), c);
    }
}

// The timeline, with the watch's own font.
(:native)
class NativeTimeline extends TimelineView {
    function initialize() {
        TimelineView.initialize();
    }

    protected function font() as FontType {
        return Graphics.FONT_XTINY;
    }

    protected function text(dc as Dc, s as String, width as Number, height as Number) as String {
        return NativeText.fit(s, Graphics.FONT_XTINY, width, height);
    }
}
