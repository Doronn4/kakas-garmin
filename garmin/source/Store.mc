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
    var stamp = 0;   // bumped when the stored summary changes, so the app knows to read it again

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

    // The summary is kept in parts, because the glance and the background have only
    // 32 KB on the older watches (Forerunner 245 Music, 745, 945) and a full summary does not
    // fit there: "sum" is the app's last full summary, "lite" the background's since then
    // (today only, no lists), and "gl" the little the glance shows. "evs" is the whole day's
    // events, since the lite summary has only those still to come.
    function forget() as Void {
        stamp++;
        Application.Storage.deleteValue("sum");
        Application.Storage.deleteValue("lite");
        Application.Storage.deleteValue("gl");
        Application.Storage.deleteValue("evs");
    }

    // The app's view: the full summary, updated by the background's lite one of the same day.
    // A lite one from a later day replaces it, as a full one would.
    function summary() as Dictionary? {
        var s = Application.Storage.getValue("sum");
        var l = Application.Storage.getValue("lite");
        if (!(l instanceof Dictionary)) {
            return s instanceof Dictionary ? s : null;
        }
        var a = Application.Storage.getValue("evs");
        if (a instanceof Dictionary && sameDay(a, l)) {
            l.put("ev", list(a, "ev"));
        }
        if (!(s instanceof Dictionary) || !sameDay(s, l)) {
            return l;
        }
        // The locations are only in the full one.
        var full = list(s, "ev");
        var ev = list(l, "ev");
        for (var i = 0; i < ev.size(); i++) {
            var e = ev[i] as Array;
            var j = find(full, e);
            if (j >= 0 && e.size() > 3 && (full[j] as Array).size() > 3) {
                e[3] = (full[j] as Array)[3];
            }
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
        stamp++;
        var ev = list(d, "ev");
        var all = [] as Array;
        for (var i = 0; i < ev.size(); i++) {
            var e = ev[i] as Array;
            all.add([e[0], e[1], e[2], "", e.size() > 4 ? e[4] : ""]);
        }
        var a = Application.Storage.getValue("evs");
        if (lite && a instanceof Dictionary && sameDay(a, d)) {
            all = keepPast(list(a, "ev"), all);
        }
        Application.Storage.setValue("evs", { "day" => d.get("day"), "ev" => all } as Dictionary<String, Application.PropertyValueType>);
        var prev = Application.Storage.getValue("gl");
        Application.Storage.setValue("gl", glanceOf(d, prev instanceof Dictionary ? prev : null, all));
        if (lite) {
            Application.Storage.setValue("lite", d);
        } else {
            Application.Storage.setValue("sum", d);
            Application.Storage.deleteValue("lite");
        }
    }

    // The glance's keys, and the next 12 events as [start, end, title], with the kind only for a
    // break or a meal. The glance has about 4 KB for all of it on the older watches, and
    // shows one line, so a title is cut to 32 characters. A lite summary lacks some
    // counts (feedback, "mb"): those stay as the last full one had them that day.
    function glanceOf(d as Dictionary, prev as Dictionary?, all as Array) as Dictionary {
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
        var now = nowMinutes();
        var out = [] as Array;
        for (var i = 0; i < all.size() && out.size() < 12; i++) {
            var e = all[i] as Array;
            if (!isOver(e, now)) {
                var title = e[2] as String;
                if (title.length() > 32) {
                    title = title.substring(0, 32) as String;
                }
                out.add(filler(e) ? [e[0], e[1], title, "", e[4]] : [e[0], e[1], title]);
            }
        }
        g.put("ev", out);
        return g;
    }

    function sameDay(a as Dictionary, b as Dictionary) as Boolean {
        var day = a.get("day");
        return day != null && day.equals(b.get("day"));
    }

    // The lite list is the events still to come: the ones already over stay from `old`, in their
    // place by start time (both lists are sorted by it).
    function keepPast(old as Array, fresh as Array) as Array {
        var now = nowMinutes();
        var out = [] as Array;
        var j = 0;
        for (var i = 0; i <= fresh.size(); i++) {
            var f = i < fresh.size() ? fresh[i] as Array : null;
            while (j < old.size() && (f == null || minutes((old[j] as Array)[0]) <= minutes(f[0]))) {
                var o = old[j] as Array;
                if (isOver(o, now) && find(fresh, o) < 0) {
                    out.add(o);
                }
                j++;
            }
            if (f != null) {
                out.add(f);
            }
        }
        return out;
    }

    // The index in `list` of an event with the same start and title as `e`, or -1.
    function find(list as Array, e as Array) as Number {
        for (var i = 0; i < list.size(); i++) {
            var x = list[i] as Array;
            if ((e[0] as String).equals(x[0]) && (e[2] as String).equals(x[2])) {
                return i;
            }
        }
        return -1;
    }

    // From the glance, which has no memory for the day's events: only makes sure that a
    // background run is set. The background and the app set the exact times (Alerts.scheduleNext).
    function schedule() as Void {
        if (linked() && Background.getTemporalEventRegisteredTime() == null) {
            Background.registerForTemporalEvent(new Time.Duration(REFRESH_SECONDS));
        }
    }

    // ---------- settings, kept on the watch (the settings menu) ----------

    // Minutes before an event to alert, 0 for no alerts. 5 unless set.
    function alertLead() as Number {
        var v = Application.Storage.getValue("sAlert");
        return v instanceof Number ? v : 5;
    }

    // Leave breaks, meals and prayers out of "next" and the alerts. On unless set.
    function skipOn() as Boolean {
        return Application.Storage.getValue("sSkip") != false;
    }

    // A wake-up with the day's first event, a while before it. On unless set.
    function briefOn() as Boolean {
        return Application.Storage.getValue("sBrief") != false;
    }

    // A break, a meal or prayers (the kind, ev[4], is from the server).
    function filler(e as Array) as Boolean {
        return e.size() > 4 && ("b".equals(e[4]) || "m".equals(e[4]));
    }

    // The day's first event that counts (breaks and meals skipped when that is on), or null.
    function firstReal(ev as Array, skip as Boolean) as Array? {
        for (var i = 0; i < ev.size(); i++) {
            var e = ev[i] as Array;
            if (minutes(e[0]) >= 0 && !(skip && filler(e))) {
                return e;
            }
        }
        return null;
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
        var ev = list(sum, "ev");
        // A break or a meal now gives way to the next real event, when skipping them is on.
        var skip = skipOn();
        var filling = null;
        for (var i = 0; i < ev.size(); i++) {
            var e = ev[i] as Array;
            var start = minutes(e[0]);
            var end = minutes(e[1]);
            var f = skip && filler(e);
            if (start >= 0 && start <= now && now < end) {
                if (!f) {
                    return "עכשיו: " + e[2];
                }
                if (filling == null) {
                    filling = e;
                }
            } else if (start > now && !f) {
                return e[0] + " " + e[2];
            }
        }
        return filling != null ? "עכשיו: " + (filling as Array)[2] : "אין עוד אירועים";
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
