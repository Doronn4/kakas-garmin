// What the watch keeps: the server URL (a build-time property), the pairing token and the
// last summary, plus the little clock helpers the glance and the page share.
import Toybox.Application;
import Toybox.Background;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.Time.Gregorian;

(:background, :glance)
module Store {
    const REFRESH_SECONDS = 900;

    function server() as String {
        var url = Application.Properties.getValue("ServerUrl");
        if (!(url instanceof String)) { return ""; }
        // A watch that had the app before keeps the saved value, not the new default in
        // properties.xml. The old address no longer exists.
        if (url.find("phototakeoutfix") != null) { return "https://kakas-mcp.doronm.workers.dev"; }
        return url;
    }

    function configured() as Boolean {
        if (Mode.DIRECT) {
            return Mode.URL.length() > 8;
        }
        var s = server();
        return s.length() > 8 && s.find("REPLACE-ME") == null;
    }

    // Has a way to get data: the direct build always (its login is built in), else a pairing.
    function linked() as Boolean {
        return Mode.DIRECT || token() != null;
    }

    function token() as String? {
        var t = Application.Storage.getValue("token");
        if (t instanceof String) { return t; }
        // One from the cable installer that the app has not opened to take yet (the glance and
        // the background run before it does).
        var p = Application.Properties.getValue("PairToken");
        return p instanceof String && p.length() > 0 ? p : null;
    }

    // The cable installer signs a watch in by writing a token into the app's settings file.
    // Opening the app moves it to Storage, replacing any older pairing, and clears the
    // setting so the token is not left where the USB cable can read it. Not from the
    // background: it may not write settings.
    function takeInstalled() as Void {
        var p = Application.Properties.getValue("PairToken");
        if (p instanceof String && p.length() > 0) {
            Application.Storage.setValue("token", p);
            forget(); // it may be another account's
            Application.Properties.setValue("PairToken", "");
        }
    }

    function setToken(t as String?) as Void {
        if (t == null) {
            Application.Storage.deleteValue("token");
            forget();
        } else {
            Application.Storage.setValue("token", t);
        }
    }

    // The summary is kept in three parts, because the glance and the background have only
    // 32 KB on the older watches (Forerunner 245 Music, 745, 945) and a full summary does not
    // fit there: "sum" is the app's last full summary, "lite" the background's since then
    // (today only, no lists), and "gl" the little the glance shows.
    function forget() as Void {
        drop();
        Application.Storage.deleteValue("sum");
        Application.Storage.deleteValue("lite");
        Application.Storage.deleteValue("gl");
    }

    // The app's view: the full summary, updated by the background's lite one of the same day.
    // A lite one from a later day replaces it, as a full one would.
    //
    // Reading it from flash is slow and the screens ask for it on every draw, so it is kept in
    // memory until something new is saved: drop(). (The background is another process: what
    // it saves comes with onBackgroundData.)
    var _sum = null;
    var _ev = null;     // events() of _sum

    function drop() as Void {
        _sum = null;
        _ev = null;
    }

    function summary() as Dictionary? {
        if (_sum == null) {
            _sum = load();
        }
        return _sum;
    }

    function load() as Dictionary? {
        var s = Application.Storage.getValue("sum");
        var l = Application.Storage.getValue("lite");
        if (!(l instanceof Dictionary)) {
            return s instanceof Dictionary ? s : null;
        }
        if (!(s instanceof Dictionary) || !sameDay(s, l)) {
            return l;
        }
        var keys = l.keys();
        for (var i = 0; i < keys.size(); i++) {
            s.put(keys[i], l.get(keys[i]));
        }
        return s;
    }

    // What the glance reads: its own small copy. A watch that updated the app has none until
    // the next fetch: until then it shows the full summary if there is memory for it, or
    // "waiting for data".
    function glance() as Dictionary? {
        var g = Application.Storage.getValue("gl");
        if (g instanceof Dictionary) {
            return g;
        }
        return System.getSystemStats().freeMemory > 48000 ? summary() : null;
    }

    // A summary from the server. Neither save loads the full one: the background could not.
    function save(d as Dictionary, lite as Boolean) as Void {
        drop();
        var prev = Application.Storage.getValue("gl");
        Application.Storage.setValue("gl", glanceOf(d, prev instanceof Dictionary ? prev : null));
        if (lite) {
            Application.Storage.setValue("lite", d);
        } else {
            Application.Storage.setValue("sum", d);
            Application.Storage.deleteValue("lite");
        }
    }

    // The glance's keys, and today's events as [start, end, title]. A lite summary lacks some
    // counts (feedback, "mb"): those stay as the last full one had them that day.
    function glanceOf(d as Dictionary, prev as Dictionary?) as Dictionary {
        var g = {} as Dictionary<String, Object>;
        var keys = ["day", "upd", "inq", "lt", "dt", "mb", "pl", "fm"];
        var same = prev != null && sameDay(prev, d);
        for (var i = 0; i < keys.size(); i++) {
            var v = d.get(keys[i]);
            if (v == null && same) {
                v = (prev as Dictionary).get(keys[i]);
            }
            if (v != null) {
                g.put(keys[i], v as Object);
            }
        }
        var ev = list(d, "ev");
        var out = [];
        for (var i = 0; i < ev.size(); i++) {
            var e = ev[i] as Array;
            out.add([e[0], e[1], e[2]]);
        }
        g.put("ev", out);
        return g;
    }

    function sameDay(a as Dictionary, b as Dictionary) as Boolean {
        var day = a.get("day");
        return day != null && day.equals(b.get("day"));
    }

    // Is there a way to the internet: the phone, or the watch's own (LTE)?
    function online() as Boolean {
        var ds = System.getDeviceSettings();
        return ds.phoneConnected || (ds has :connectionAvailable && ds.connectionAvailable);
    }

    function schedule() as Void {
        if (linked()) {
            Background.registerForTemporalEvent(new Time.Duration(REFRESH_SECONDS));
        }
    }

    function today() as String {
        var i = Gregorian.info(Time.now(), Time.FORMAT_SHORT);
        return Lang.format("$1$-$2$-$3$", [i.year, (i.month as Number).format("%02d"), i.day.format("%02d")]);
    }

    function nowMinutes() as Number {
        var c = System.getClockTime();
        return c.hour * 60 + c.min;
    }

    // "08:30" to 510; anything else to -1.
    function minutes(s) as Number {
        if (!(s instanceof String) || s.length() < 5) {
            return -1;
        }
        var h = s.substring(0, 2).toNumber();
        var m = s.substring(3, 5).toNumber();
        return (h == null || m == null) ? -1 : h * 60 + m;
    }

    function num(d, key as String) as Number {
        var v = d == null ? null : d.get(key);
        return v instanceof Number ? v : 0;
    }

    function list(d, key as String) as Array {
        var v = d == null ? null : d.get(key);
        return v instanceof Array ? v : [];
    }

    // The day's events to show: all of them, or without the prayers if the user hid those (in
    // the watch's menu). What is saved always has them, so turning it back is immediate.
    function events(sum) as Array {
        var kept = sum != null && sum == _sum;
        if (kept && _ev != null) {
            return _ev as Array;
        }
        var ev = list(sum, "ev");
        if (prayersHidden()) {
            ev = withoutPrayers(ev);
        }
        if (kept) {
            _ev = ev;
        }
        return ev;
    }

    function withoutPrayers(ev as Array) as Array {
        var out = [];
        for (var i = 0; i < ev.size(); i++) {
            if (!isPrayer(ev[i] as Array)) {
                out.add(ev[i]);
            }
        }
        return out;
    }

    function prayersHidden() as Boolean {
        return Application.Storage.getValue("noPray") == true;
    }

    function hidePrayers(hide as Boolean) as Void {
        Application.Storage.setValue("noPray", hide);
        _ev = null;
    }

    // The site does not mark prayers, so they are told by the title. When in doubt an event
    // stays: a prayer shown is better than a lesson missed.
    function isPrayer(e as Array) as Boolean {
        if (!(e[2] instanceof String)) {
            return false;
        }
        var t = e[2] as String;
        if (t.find("תפיל") != null || t.find("שחרית") != null) {
            // Not a meal with a prayer, a lesson about one, or what comes after one.
            var keep = ["ארוח", "שיעור", "אחרי", "לאחר"];
            for (var i = 0; i < keep.size(); i++) {
                if (t.find(keep[i]) != null) {
                    return false;
                }
            }
            return true;
        }
        // These have other meanings too (a moderator, Arabic), so they must be the whole title:
        // "מנחה", "מנחה וערבית", "ערבית 19:30".
        if (t.length() > 24) {
            return false;
        }
        var chars = t.toCharArray();
        var word = "";
        var found = "";
        for (var i = 0; i <= chars.size(); i++) {
            var c = i < chars.size() ? chars[i].toNumber() : 0;
            if (c >= 0x5D0 && c <= 0x5EA) {
                word += chars[i];
            } else if (word.length() > 0) {
                if (!word.equals("מנחה") && !word.equals("ערבית") && !word.equals("וערבית") && !word.equals("מעריב") && !word.equals("ומעריב")) {
                    return false;
                }
                found = found.length() == 0 ? word : "+";
                word = "";
            }
        }
        // "ערבית" alone before the afternoon is an Arabic lesson.
        return found.length() > 0 && !(found.equals("ערבית") && minutes(e[0]) < 960);
    }

    // Today's summary, but more than an hour old (the phone has not been reachable).
    function old(sum) as Boolean {
        if (sum == null || !today().equals(sum.get("day"))) {
            return false;
        }
        var upd = minutes(sum.get("upd"));
        return upd >= 0 && nowMinutes() - upd > 60;
    }

    // The glance's two lines: the event now or next, and what is open.
    function nextLine(sum) as String {
        if (!linked()) {
            return "פתחו כדי לחבר את הקקסיה";
        }
        if (sum == null) {
            return "ממתין לנתונים…";
        }
        if (!today().equals(sum.get("day"))) {
            return "ממתין לעדכון של היום…";
        }
        var now = nowMinutes();
        var ev = events(sum);
        var top = current(ev, now);
        if (top.size() > 0) {
            var e = ev[top[0]] as Array;
            return (isNow(e, now) ? "עכשיו: " : e[0] + " ") + e[2];
        }
        return "אין עוד אירועים";
    }

    // The glance's second line when two events are on at once (or start together): the other
    // one, "וגם: …". "" if there is none, or the data is old, which matters more.
    function alsoLine(sum) as String {
        if (sum == null || !linked() || !today().equals(sum.get("day")) || old(sum)) {
            return "";
        }
        var ev = events(sum);
        var top = current(ev, nowMinutes());
        return top.size() < 2 ? "" : "וגם: " + (ev[top[1]] as Array)[2];
    }

    // The events to show first, as their places in `ev`: all that are on now, the first to end
    // first (so what lasts all day comes last); if none is, the next one, with any that start
    // at the same time. Empty if there are no more today.
    function current(ev as Array, now as Number) as Array<Number> {
        var on = [] as Array<Number>;
        var next = [] as Array<Number>;
        var first = 9999;
        for (var i = 0; i < ev.size(); i++) {
            var e = ev[i] as Array;
            var start = minutes(e[0]);
            if (start < 0 || isOver(e, now)) {
                continue;
            }
            if (start <= now) {
                var at = on.size();
                on.add(i);
                while (at > 0 && endOf(ev[on[at - 1]] as Array) > endOf(e)) {
                    on[at] = on[at - 1];
                    at--;
                }
                on[at] = i;
            } else if (start < first) {
                first = start;
                next = [i] as Array<Number>;
            } else if (start == first) {
                next.add(i);
            }
        }
        return on.size() > 0 ? on : next;
    }

    function isNow(e as Array, now as Number) as Boolean {
        var start = minutes(e[0]);
        return start >= 0 && start <= now && !isOver(e, now);
    }

    // When an event ends: an hour after its start if it does not say (as in isOver).
    function endOf(e as Array) as Number {
        var end = minutes(e[1]);
        return end >= 0 ? end : minutes(e[0]) + 60;
    }

    function countsLine(sum) as String {
        if (sum == null || !linked()) {
            return "";
        }
        if (old(sum)) {
            return "לא עודכן מאז " + sum.get("upd");
        }
        return counts(sum);
    }

    // An event is over at its end, or an hour after its start if it has no end.
    function isOver(e as Array, now as Number) as Boolean {
        var start = minutes(e[0]);
        var end = minutes(e[1]);
        return (end >= 0 && end <= now) || (end < 0 && start >= 0 && start + 60 <= now);
    }

    // How much is open: "פניות 1 · סקרים 3", or "אין משהו פתוח".
    function counts(sum) as String {
        var parts = [] as Array<String>;
        if (num(sum, "inq") > 0) {
            parts.add("פניות " + num(sum, "inq"));
        }
        if (num(sum, "lt") > 0) {
            parts.add("משימות " + num(sum, "lt"));
        }
        if (num(sum, "dt") > 0) {
            parts.add("הגשות " + num(sum, "dt"));
        }
        if (num(sum, "mb") > 0) {
            parts.add("משובים " + num(sum, "mb"));
        }
        if (num(sum, "pl") > 0) {
            parts.add("סקרים " + num(sum, "pl"));
        }
        if (num(sum, "fm") > 0) {
            parts.add("טפסים " + num(sum, "fm"));
        }
        if (parts.size() == 0) {
            return "אין משהו פתוח";
        }
        var s = parts[0];
        for (var i = 1; i < parts.size(); i++) {
            s += " · " + parts[i];
        }
        return s;
    }
}
