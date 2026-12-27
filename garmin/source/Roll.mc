// The team's roll call (the site's ממ"יה): who is here, and why the others are not. Counting never
// waits for the phone: the watch keeps the team's list, a tap changes it here at once, and what
// changed waits in Storage until it can be sent, from here (tick()) or by the background run
// (RollSend.mc). Only the first list has to come from the server before a count.
//
// In Storage: "rc" is the list as the server last gave it, "rcq" what changed here since, and
// "rca" the server's answer to the background, for the app to take in (settle()).
import Toybox.Application;
import Toybox.Attention;
import Toybox.Communications;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.PersistedContent;
import Toybox.System;
import Toybox.Time;
import Toybox.WatchUi;

module Roll {
    // A person in the list, as the server sends them.
    enum { ID, NAME, HERE, WHY, COMMANDER }

    const OLD = 43200;      // seconds: a change that could not be sent for 12 hours is dropped
    const OPEN = 60;        // seconds between fetches of the list while it is on the screen
    const CLOSED = 1800;    // and while it is not, so that a count can start without a phone
    const STUCK = 60;

    var people = null;      // the list as it is on the screen: the server's, and the changes here
    var started = 0;        // when this count started and ended, by the watch's clock, or 0
    var ended = 0;
    var until = 0;          // when an ended count is cleared, as the site does
    var refused = false;    // the site does not let this user count
    var menu = null;        // the list's screen, while it is open

    var _q = null;          // changes to send: see queue()
    var _sent = null;       // what the request on its way holds
    var _busy = false;
    var _since = 0;
    var _next = 0;
    var _fails = 0;
    var _online = true;
    var _minutes = 15;      // from the end of a count until it is cleared
    var _got = 0;           // when the list came
    var _main = null;
    var _in = null;         // gets the server's answers

    function now() as Number {
        return Time.now().value();
    }

    // Is there a roll call for this user?
    function offered() as Boolean {
        if (Mode.DIRECT) {
            return false;
        }
        var sum = Saved.summary();
        return (sum != null && sum.get("rc") != null) || Application.Storage.getValue("rc") != null;
    }

    function waiting() as Boolean {
        return _q != null;
    }

    function failing() as Boolean {
        return _fails > 0 && !_busy;
    }

    function here() as Number {
        var n = 0;
        for (var i = 0; people != null && i < (people as Array).size(); i++) {
            n += (people as Array<Array>)[i][HERE] as Number;
        }
        return n;
    }

    // ---------- the list and the changes ----------

    // From Storage: the server's list with the changes made here on top.
    function load() as Void {
        var s = Application.Storage;
        var q = s.getValue("rcq");
        _q = q instanceof Dictionary && now() - (q.get("t") as Number) < OLD ? q : null;
        if (q != null && _q == null) {
            s.deleteValue("rcq");
        }
        var rc = s.getValue("rc");
        people = null;
        started = 0;
        ended = 0;
        until = 0;
        if (!(rc instanceof Dictionary)) {
            return;
        }
        people = Store.list(rc, "m");
        started = rc.get("s") as Number;
        ended = rc.get("f") as Number;
        until = rc.get("u") as Number;
        _minutes = rc.get("a") as Number;
        _got = rc.get("t") as Number;
        if (_q != null) {
            var d = _q as Dictionary;
            var m = d.get("m") as Dictionary;
            var r = d.get("r") as Dictionary;
            var all = people as Array<Array>;
            for (var i = 0; i < all.size(); i++) {
                var p = all[i];
                if (d.get("c") as Number > 0) {
                    p[HERE] = 0;
                }
                if (m.get(p[ID]) != null) {
                    p[HERE] = (m.get(p[ID]) as Array)[0];
                }
                if (r.get(p[ID]) != null) {
                    p[WHY] = (r.get(p[ID]) as Array)[0];
                }
            }
            var st = d.get("st") as Array<Number>;
            started = st[0];
            ended = st[1];
            until = st[2];
        }
        expire();
    }

    // The changes, by person so that they stay few: "m" marks {id: [1 or 0, when]}, "r" reasons
    // {id: [text, when]}, "c" when the list was cleared before them, "f" the counts that ended
    // [start, end, here, of], "e" whether the last of those is the one on the screen. For the watch
    // only: "t" the last change, "st" the count's times.
    function queue() as Dictionary {
        if (_q == null) {
            _q = { "m" => {}, "r" => {}, "c" => 0, "f" => [], "e" => 0 };
        }
        return _q as Dictionary;
    }

    function save() as Void {
        var q = queue();
        q.put("t", now());
        q.put("st", [started, ended, until]);
        Application.Storage.setValue("rcq", q as Dictionary<String, Application.PropertyValueType>);
        if (!Store.online()) {
            Alerts.scheduleNext();      // the background sends it, should the app be closed
        }
        redraw();
    }

    // The site clears an ended count after a while (15 minutes, unless set there).
    function expire() as Boolean {
        if (ended == 0 || now() < until) {
            return false;
        }
        reset();
        if (_q != null) {
            // The server gets the ended count, but the marks after it start from an empty list.
            var q = queue();
            q.put("m", {});
            q.put("c", now());
            q.put("e", 0);
            save();
        }
        return true;
    }

    function reset() as Void {
        started = 0;
        ended = 0;
        until = 0;
        for (var i = 0; i < (people as Array).size(); i++) {
            (people as Array<Array>)[i][HERE] = 0;
        }
    }

    function put(p as Array, on as Number) as Void {
        p[HERE] = on;
        (queue().get("m") as Dictionary).put(p[ID], [on, now()]);
    }

    // The first mark starts the count and, as on the site, marks the team's commander, who counts.
    function begin() as Void {
        if (started != 0 || ended != 0 || here() > 0) {
            return;
        }
        started = now();
        for (var i = 0; i < (people as Array).size(); i++) {
            var p = (people as Array<Array>)[i];
            if (p[COMMANDER] == 1) {
                put(p, 1);
            }
        }
    }

    function toggle(p as Array) as Void {
        expire();
        var on = p[HERE] == 1 ? 0 : 1;
        if (on == 1) {
            begin();
        }
        put(p, on);
        save();
    }

    function markAll() as Void {
        expire();
        begin();
        for (var i = 0; i < (people as Array).size(); i++) {
            var p = (people as Array<Array>)[i];
            if (p[HERE] != 1) {
                put(p, 1);
            }
        }
        save();
    }

    function because(p as Array, why as String) as Void {
        p[WHY] = why;
        (queue().get("r") as Dictionary).put(p[ID], [why, now()]);
        save();
    }

    function finish() as Void {
        expire();
        var q = queue();
        var f = q.get("f") as Array;
        f.add([started, now(), here(), (people as Array).size()]);
        if (f.size() > 5) {
            q.put("f", f.slice(1, null));
        }
        q.put("e", 1);
        started = 0;
        ended = now();
        until = ended + _minutes * 60;
        save();
    }

    function clear() as Void {
        reset();
        var q = queue();
        q.put("m", {});
        q.put("c", now());
        q.put("e", 0);
        save();
    }

    // ---------- the server ----------

    // Every few seconds while the app is open, from MainView.
    function tick(main as MainView) as Void {
        if (Mode.DIRECT || !Store.linked()) {
            return;
        }
        _main = main;
        if (people == null && !_busy) {
            if (!refused && !offered()) {
                return;
            }
            if (_got == 0) {
                _got = -1;
                load();
            }
        }
        settle();
        if (people != null && expire()) {
            redraw();
        }
        var t = now();
        if (_busy) {
            if (t - _since <= STUCK) {
                return;
            }
            _sent = null;       // a late answer is not for the next request
            (_main as MainView).cancel();
            _busy = false;
            failed();
        }
        var online = Store.online();
        if (online != _online) {
            _online = online;
            redraw();
        }
        if (!online) {
            _next = 0;      // right away when the phone is back
            return;
        }
        if (t < _next) {
            return;
        }
        var age = t - _got;
        var get = people == null ? !refused
            : (menu != null ? age >= OPEN : (age >= CLOSED && Store.every() != 0));
        if (_q != null || get) {
            send();
        }
    }

    function send() as Void {
        // After pairing again, first only asks for the list: see unsure().
        var q = _q == null || Application.Storage.getValue("rcd") != null ? {} : copy(_q as Dictionary);
        q.put("now", now());
        _sent = q;
        _busy = true;
        _since = now();
        if (_in == null) {
            _in = new RollAnswer();
        }
        Communications.makeWebRequest(
            Store.server() + "/watch/rollcall",
            q,
            {
                :method => Communications.HTTP_REQUEST_METHOD_POST,
                :headers => { "Authorization" => "Bearer " + Store.token(), "Content-Type" => Communications.REQUEST_CONTENT_TYPE_JSON },
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
            },
            (_in as RollAnswer).method(:onAnswer)
        );
        redraw();
    }

    // Marks can be made while the request is out, so it holds a copy.
    function copy(q as Dictionary) as Dictionary {
        var out = {};
        var keys = q.keys();
        for (var i = 0; i < keys.size(); i++) {
            var v = q.get(keys[i]);
            if (v instanceof Dictionary) {
                v = copy(v);
            } else if (v instanceof Array) {
                v = v.slice(null, null);
            }
            out.put(keys[i], v);
        }
        return out;
    }

    function answer(code as Number, data) as Void {
        var sent = _sent;
        _busy = false;
        _sent = null;
        if (sent == null || !Store.linked()) {
            return;
        }
        if (code == 200 && data instanceof Dictionary) {
            _fails = 0;
            _next = 0;
            take(sent as Dictionary, data);
        } else {
            failed();
            if (code == 401 && _main != null) {
                (_main as MainView).refresh();      // its own answer says what to do
            }
        }
        redraw();
    }

    function failed() as Void {
        _next = now() + (_fails > 4 ? 300 : 15 << _fails);
        _fails++;
    }

    // An answer that came to the background.
    function settle() as Void {
        var a = Application.Storage.getValue("rca");
        if (a instanceof Dictionary) {
            Application.Storage.deleteValue("rca");
            take(a.get("q") as Dictionary, a.get("a") as Dictionary);
            redraw();
        }
    }

    // The server's list, which has what was sent in it. What changed here since stays on top.
    function take(sent as Dictionary, data as Dictionary) as Void {
        var s = Application.Storage;
        if (data.get("no") != null) {
            refused = true;
            forget();
            return;
        }
        if (!(data.get("m") instanceof Array)) {
            failed();
            return;
        }
        refused = false;
        if (s.getValue("rcd") != null) {
            s.deleteValue("rcd");
            var was = Store.list(s.getValue("rc") as Dictionary, "m") as Array<Array>;
            var is = data.get("m") as Array<Array>;
            var same = false;
            for (var i = 0; i < is.size() && was.size() > 0; i++) {
                same = same || (is[i][ID] as String).equals(was[0][ID]);
            }
            if (!same) {
                _q = null;      // another account's team
                s.deleteValue("rcq");
            }
        }
        if (_q != null && sent.get("m") != null) {
            var q = _q as Dictionary;
            drop(q.get("m") as Dictionary, sent.get("m") as Dictionary);
            drop(q.get("r") as Dictionary, sent.get("r") as Dictionary);
            if ((q.get("c") as Number) == sent.get("c")) {
                q.put("c", 0);
            }
            var f = q.get("f") as Array<Array>;
            var had = sent.get("f") as Array<Array>;
            while (f.size() > 0 && had.size() > 0 && (f[0][1] as Number) <= (had[had.size() - 1][1] as Number)) {
                f = f.slice(1, null);
            }
            q.put("f", f);
            if (f.size() == 0) {
                q.put("e", 0);
            }
            if ((q.get("m") as Dictionary).size() == 0 && (q.get("r") as Dictionary).size() == 0 && q.get("c") == 0 && f.size() == 0) {
                _q = null;
                s.deleteValue("rcq");
            } else {
                s.setValue("rcq", q as Dictionary<String, Application.PropertyValueType>);
            }
        }
        // The server's times, by the watch's clock.
        var t = now();
        var skew = t - (data.get("n") as Number);
        var at = data.get("s") as Number;
        s.setValue("rc", {
            "m" => data.get("m"), "s" => at > 0 ? at + skew : 0, "f" => data.get("f"),
            "u" => t + (data.get("x") as Number), "a" => data.get("a"), "t" => t
        } as Dictionary<String, Application.PropertyValueType>);
        load();
        if (menu != null) {
            (menu as RollMenu).fill();
        }
    }

    // Removes what was sent, unless it changed again since.
    function drop(from as Dictionary, sent as Dictionary) as Void {
        var keys = sent.keys();
        for (var i = 0; i < keys.size(); i++) {
            var a = from.get(keys[i]) as Array?;
            var b = sent.get(keys[i]) as Array;
            if (a != null && a[1] == b[1] && (a[0] as Object).equals(b[0])) {
                from.remove(keys[i]);
            }
        }
    }

    // The watch has to be paired again, maybe only because the sign-in ended: a count that was not
    // sent is kept until the next list says whose team it is.
    function unsure() as Void {
        if (Application.Storage.getValue("rc") != null) {
            Application.Storage.setValue("rcd", true);
        }
        Application.Storage.deleteValue("rca");
        _sent = null;
        _busy = false;
        _next = 0;
    }

    // The watch was disconnected, or its user may not count. (Not in Store.forget(): the glance
    // loads that, and on the older watches it has no memory left.)
    function forget() as Void {
        Application.Storage.deleteValue("rc");
        Application.Storage.deleteValue("rcq");
        Application.Storage.deleteValue("rca");
        Application.Storage.deleteValue("rcd");
        people = null;
        _q = null;
        _sent = null;
        _busy = false;
        _got = -1;
        if (menu != null) {
            (menu as RollMenu).fill();
        }
    }

    function redraw() as Void {
        if (menu != null) {
            WatchUi.requestUpdate();
        }
    }
}

// A module has no method() to give the request.
class RollAnswer {
    function initialize() {
    }

    function onAnswer(code as Number, data as Dictionary or String or ByteArray or PersistedContent.Iterator or Null) as Void {
        Roll.answer(code, data);
    }
}

// The team, as one of the watch's own menus. A tap or START marks a person, or takes the mark
// back. The order is the site's when the list opens (who is missing without a reason, with one,
// who is here) and then stays, so that nobody moves from under the finger.
class RollMenu extends WatchUi.CustomMenu {
    private var _count = 0;
    private var _absent as Boolean;     // the second list: who is missing, to write why

    function initialize(absent as Boolean) {
        _absent = absent;
        CustomMenu.initialize(Graphics.getFontHeight(Ui.fs) * 82 / 45, Graphics.COLOR_BLACK, {
            :title => new RollTitle(absent),
            :titleItemHeight => Ui.height * 130 / 454
        });
        add();
    }

    private function add() as Void {
        var all = Roll.people as Array<Array>?;
        _count = 0;
        if (all == null || all.size() == 0) {
            put(new HebItem(:none, Roll.refused ? "אין לך הרשאה לספור" : (all != null ? "אין אנשים בצוות" : (Store.online() ? "טוען את הצוות…" : "צריך טלפון בפעם הראשונה")), null, Ui.fs));
            return;
        }
        for (var kind = 0; kind < (_absent ? 2 : 3); kind++) {
            for (var i = 0; i < all.size(); i++) {
                var p = all[i];
                if ((p[Roll.HERE] == 1 ? 2 : ((p[Roll.WHY] as String).length() > 0 ? 1 : 0)) == kind) {
                    put(new RollItem(p[Roll.ID] as String));
                }
            }
        }
        if (_absent) {
            if (_count == 0) {
                put(new HebItem(:none, "כולם נוכחים", Ui.NOW, Ui.fs));
            }
            return;
        }
        put(new HebItem(:why, "סיבות היעדרות", Ui.ACCENT, Ui.fs));
        put(new HebItem(:all, "סימון כולם", Ui.ACCENT, Ui.fs));
        put(new HebItem(:finish, "סיום ספירה", Ui.ACCENT, Ui.fs));
        put(new HebItem(:clear, "ניקוי הרשימה", Ui.WARN, Ui.fs));
    }

    private function put(item as WatchUi.CustomMenuItem) as Void {
        addItem(item);
        _count++;
    }

    // A new list came. If it has the same people, nothing moves: they draw themselves again.
    function fill() as Void {
        var all = Roll.people as Array?;
        var same = 0;
        for (var i = 0; i < _count; i++) {
            var it = getItem(i);
            if (it instanceof RollItem) {
                same = it.person() != null ? same + 1 : -999;
            }
        }
        if (_absent ? same > 0 : (all != null && all.size() > 0 && same == all.size())) {
            return;
        }
        for (var i = _count - 1; i >= 0; i--) {
            deleteItem(i);
        }
        add();
    }
}

// "10/12", and under it how the count stands with the site.
class RollTitle extends WatchUi.Drawable {
    private var _absent as Boolean;

    function initialize(absent as Boolean) {
        Drawable.initialize({});
        _absent = absent;
    }

    function draw(dc as Dc) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var just = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;
        var all = Roll.people as Array?;
        dc.setColor(Ui.ACCENT, Graphics.COLOR_TRANSPARENT);
        if (_absent || all == null || all.size() == 0) {
            dc.drawText(w / 2, h * 2 / 3, Ui.fl, Rtl.fit(dc, _absent ? "למה חסר?" : "ממ\"יה", Ui.fl, w * 2 / 3), just);
            return;
        }
        var n = Roll.here();
        dc.setColor(n == all.size() ? Ui.NOW : Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(w / 2, h * 40 / 100, Ui.fl, n + "/" + all.size(), just);
        var note = Roll.waiting() ? (!Store.online() ? "יישלח כשיהיה טלפון" : (Roll.failing() ? "אין תשובה, ינסה שוב" : "שולח לאתר…")) : (Roll.ended != 0 ? "הספירה הסתיימה" : "מעודכן באתר");
        dc.setColor(Roll.waiting() ? Ui.WARN : Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(w / 2, h * 77 / 100, Ui.fs, Rtl.fit(dc, note, Ui.fs, w * 3 / 4), just);
    }
}

class RollItem extends WatchUi.CustomMenuItem {
    private var _id as String;
    private var _of = null;         // the name and reason the lines below were made from
    private var _why = null;
    private var _name = "";
    private var _line = "";

    function initialize(id as String) {
        CustomMenuItem.initialize(id, {});
        _id = id;
    }

    // Looked up each time, since every answer from the server brings a new list.
    function person() as Array? {
        var all = Roll.people as Array<Array>?;
        for (var i = 0; all != null && i < all.size(); i++) {
            if (_id.equals(all[i][Roll.ID])) {
                return all[i];
            }
        }
        return null;
    }

    function draw(dc as Dc) as Void {
        var p = person();
        if (p == null) {
            return;
        }
        Ui.smooth(dc);
        var w = dc.getWidth();
        var h = dc.getHeight();
        // The item reaches the screen's right edge, but not its left one (see EventItem).
        var sw = Ui.width;
        var edge = Ui.rect ? sw * 5 / 100 : sw * 17 / 100;
        var r = dc.getFontHeight(Ui.fs) * 16 / 45;
        var x = w - edge - r;
        var tr = x - r - sw * 14 / 454;
        if (!(p[Roll.NAME] as String).equals(_of) || !(p[Roll.WHY] as String).equals(_why)) {
            _of = p[Roll.NAME];
            _why = p[Roll.WHY];
            var tw = tr - (w - sw + edge > 8 ? w - sw + edge : 8);
            _name = Rtl.fit(dc, _of as String, Ui.fs, tw);
            _line = (_why as String).length() > 0 ? Rtl.fit(dc, _why as String, Ui.fs, tw) : "";
        }
        var on = p[Roll.HERE] == 1;
        var why = !on && _line.length() > 0;
        dc.setPenWidth(r / 5 + 1);
        if (on) {
            dc.setColor(Ui.NOW, Graphics.COLOR_TRANSPARENT);
            dc.fillCircle(x, h / 2, r);
            dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
            dc.drawLine(x - r * 5 / 10, h / 2, x - r / 8, h / 2 + r * 4 / 10);
            dc.drawLine(x - r / 8, h / 2 + r * 4 / 10, x + r * 5 / 10, h / 2 - r * 4 / 10);
        } else {
            dc.setColor(why ? Ui.WARN : Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
            dc.drawCircle(x, h / 2, r - 1);
        }
        dc.setPenWidth(1);
        var just = Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER;
        var row = dc.getFontHeight(Ui.fs) * 36 / 45;
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(tr, why ? (h - row) / 2 : h / 2, Ui.fs, _name, just);
        if (why) {
            dc.setColor(Ui.WARN, Graphics.COLOR_TRANSPARENT);
            dc.drawText(tr, (h + row) / 2, Ui.fs, _line, just);
        }
    }
}

module RollMenus {
    function open() as RollMenu {
        Roll.load();
        Roll.settle();
        var m = new RollMenu(false);
        Roll.menu = m;
        return m;
    }

    // Asked first, with what was picked on top.
    function sure(title as String, id as Symbol, yes as String) as Void {
        WatchUi.pushView(HebMenu.make(title, [[id, yes, null], [:cancel, "ביטול", null]]), new RollSureDelegate(), WatchUi.SLIDE_LEFT);
    }

    // The reasons this team has now, then the usual ones: the watch has no Hebrew keyboard.
    function reasons(p as Array) as Void {
        var list = [] as Array<String>;
        var all = Roll.people as Array<Array>;
        for (var i = 0; i < all.size() && list.size() < 6; i++) {
            var w = all[i][Roll.WHY] as String;
            if (w.length() > 0 && list.indexOf(w) < 0) {
                list.add(w);
            }
        }
        var usual = ["בתים", "גימלים", "מרפאה", "תורנות", "שמירה", "יציאה"];
        for (var i = 0; i < usual.size(); i++) {
            if (list.indexOf(usual[i]) < 0) {
                list.add(usual[i]);
            }
        }
        var now = p[Roll.WHY] as String;
        var items = [];
        for (var i = 0; i < list.size(); i++) {
            items.add([list[i], list[i], list[i].equals(now) ? Ui.NOW : null]);
        }
        items.add(["", "בלי סיבה", Ui.WARN]);
        WatchUi.pushView(HebMenu.make(p[Roll.NAME] as String, items), new RollReasonDelegate(p[Roll.ID] as String), WatchUi.SLIDE_LEFT);
    }
}

class RollDelegate extends WatchUi.Menu2InputDelegate {
    private var _absent as Boolean;

    function initialize(absent as Boolean) {
        Menu2InputDelegate.initialize();
        _absent = absent;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (item instanceof RollItem) {
            var p = item.person();
            if (p == null) {
                return;
            }
            if (_absent) {
                RollMenus.reasons(p);
                return;
            }
            Roll.toggle(p);
            if (Attention has :vibrate) {
                Attention.vibrate([new Attention.VibeProfile(40, p[Roll.HERE] == 1 ? 40 : 120)]);
            }
        } else if (id == :why) {
            WatchUi.pushView(new RollMenu(true), new RollDelegate(true), WatchUi.SLIDE_LEFT);
        } else if (id == :all) {
            RollMenus.sure("לסמן את כולם?", :all, "סימון כולם");
        } else if (id == :finish) {
            RollMenus.sure(Roll.here() + "/" + (Roll.people as Array).size(), :finish, "סיום ספירה");
        } else if (id == :clear) {
            RollMenus.sure("לנקות הכול?", :clear, "ניקוי הרשימה");
        }
    }

    function onBack() as Void {
        if (!_absent) {
            Roll.menu = null;
            if (Roll.waiting()) {
                Alerts.scheduleNext();
            }
        }
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
    }
}

class RollSureDelegate extends WatchUi.Menu2InputDelegate {
    function initialize() {
        Menu2InputDelegate.initialize();
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
        if (Roll.people == null) {
            return;
        }
        if (id == :all) {
            Roll.markAll();
        } else if (id == :finish) {
            Roll.finish();
        } else if (id == :clear) {
            Roll.clear();
        }
    }
}

class RollReasonDelegate extends WatchUi.Menu2InputDelegate {
    private var _id as String;

    function initialize(id as String) {
        Menu2InputDelegate.initialize();
        _id = id;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var p = new RollItem(_id).person();
        if (p != null) {
            Roll.because(p, item.getId() as String);
        }
        WatchUi.popView(WatchUi.SLIDE_RIGHT);
    }
}
