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
        return t instanceof String ? t : null;
    }

    function setToken(t as String?) as Void {
        if (t == null) {
            Application.Storage.deleteValue("token");
            Application.Storage.deleteValue("sum");
        } else {
            Application.Storage.setValue("token", t);
        }
    }

    function summary() as Dictionary? {
        var s = Application.Storage.getValue("sum");
        return s instanceof Dictionary ? s : null;
    }

    // A summary from the server. The background's is "lite" (today only, no lists):
    // on the same day it updates the full one instead of replacing it.
    function save(d as Dictionary) as Void {
        var cur = summary();
        var day = d.get("day");
        if (cur != null && day != null && day.equals(cur.get("day"))) {
            if (d.get("ev2") == null) {
                d.put("ev", keepPast(list(cur, "ev"), list(d, "ev")));
            }
            var keys = d.keys();
            for (var i = 0; i < keys.size(); i++) {
                cur.put(keys[i], d.get(keys[i]));
            }
            Application.Storage.setValue("sum", cur);
        } else {
            Application.Storage.setValue("sum", d);
        }
    }

    // The lite list is the events still to come: the ones already over stay from the full
    // summary, and so do the locations (the lite list has none).
    function keepPast(old as Array, fresh as Array) as Array {
        var now = nowMinutes();
        var out = [] as Array;
        for (var i = 0; i < old.size(); i++) {
            var o = old[i] as Array;
            if (isOver(o, now) && find(fresh, o) < 0) {
                out.add(o);
            }
        }
        for (var i = 0; i < fresh.size(); i++) {
            var f = fresh[i] as Array;
            var j = find(old, f);
            if (j >= 0 && f.size() > 3 && (old[j] as Array).size() > 3) {
                f[3] = (old[j] as Array)[3];
            }
            out.add(f);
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

    // The next background run: just before an alert or the morning brief when they are on,
    // else every 15 minutes (see Alerts).
    function schedule() as Void {
        if (linked()) {
            Alerts.scheduleNext();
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
