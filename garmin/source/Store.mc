// What the watch keeps: the server URL (a build-time property), the pairing token and the
// last summary, plus the little clock helpers the glance and the page share. What only the app
// uses is in Saved, since the glance loads all of this file and has little memory.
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
        drop();
        Application.Storage.deleteValue("sum");
        Application.Storage.deleteValue("lite");
        Application.Storage.deleteValue("gl");
        Application.Storage.deleteValue("evs");
    }

    // The full summary (Saved.summary() reads it) and its events(), until drop().
    var _sum = null;
    var _ev = null;

    function drop() as Void {
        _sum = null;
        _ev = null;
    }

    // What the glance reads: its own small copy. A watch that updated the app has none until
    // the next fetch: until then, "waiting for data". (Saved has the rest of the storage.)
    function glance() as Dictionary? {
        var g = Application.Storage.getValue("gl");
        return g instanceof Dictionary ? g : null;
    }

    // A summary from the server. Neither save loads the full one: the background could not.
    function save(d as Dictionary, lite as Boolean) as Void {
        drop();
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

    // The glance's keys, and the next ten events as [start, end, title], with the kind only for a
    // break or a meal. The glance has about 4 KB for all of it on the older watches, so a title
    // is cut to 32 characters (it has two short lines at most). A lite summary lacks some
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
        for (var i = 0; i < all.size() && out.size() < 10; i++) {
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
                // The server counts one that ends after midnight as over, and leaves it out.
                if ((isOver(o, now) || end(o) == 1440) && find(fresh, o) < 0) {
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

    // Is there a way to the internet: the phone, or the watch's own (LTE)?
    function online() as Boolean {
        var ds = System.getDeviceSettings();
        return ds.phoneConnected || (ds has :connectionAvailable && ds.connectionAvailable);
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

    // What the glance says when it has no event to show.
    function nextLine(sum) as String {
        if (!linked()) {
            return "פתחו כדי לחבר את הקקסיה";
        }
        if (sum == null) {
            return "ממתין לנתונים…";
        }
        return today().equals(sum.get("day")) ? "אין עוד אירועים" : "ממתין לעדכון של היום…";
    }

    // The events to show first, as their places in `ev`: all that are on now, the first to end
    // first (so what lasts all day comes last); if none is, the next one, with any that start
    // at the same time. Empty if there are no more today. With "skip breaks" on, a break or a
    // meal gives way to a real event, on now or later.
    function current(ev as Array, now as Number) as Array<Number> {
        var real = pick(ev, now, skipOn());
        return real.size() > 0 ? real : pick(ev, now, false);
    }

    function pick(ev as Array, now as Number, skip as Boolean) as Array<Number> {
        var on = [] as Array<Number>;
        var next = [] as Array<Number>;
        var first = 9999;
        for (var i = 0; i < ev.size(); i++) {
            var e = ev[i] as Array;
            var start = minutes(e[0]);
            if (start < 0 || isOver(e, now) || (skip && filler(e))) {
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

    // A length of time in minutes: "דקה", "38 דק׳", "שעה", "1:25 שע׳".
    function span(n as Number) as String {
        if (n == 1) {
            return "דקה";
        }
        var nb = (0xA0 as Number).toChar().toString();  // keeps the number with its unit
        if (n < 60) {
            return n + nb + "דק׳";
        }
        return n == 60 ? "שעה" : (n / 60) + ":" + (n % 60).format("%02d") + nb + "שע׳";
    }

    function isNow(e as Array, now as Number) as Boolean {
        var start = minutes(e[0]);
        return start >= 0 && start <= now && !isOver(e, now);
    }

    // The minute an event ends, or -1 if it does not say. One that ends at midnight or after it
    // ("22:00" to "00:00") lasts to the end of the day.
    function end(e as Array) as Number {
        var start = minutes(e[0]);
        var m = minutes(e[1]);
        return m < 0 || m == start ? -1 : (m < start ? 1440 : m);
    }

    // The same, or an hour after its start if it does not say.
    function endOf(e as Array) as Number {
        var m = end(e);
        return m >= 0 ? m : minutes(e[0]) + 60;
    }

    // An event is over at its end, or an hour after its start if it has no end.
    function isOver(e as Array, now as Number) as Boolean {
        return (minutes(e[0]) >= 0 || minutes(e[1]) >= 0) && endOf(e) <= now;
    }

    // All that is open, in one number.
    function total(sum) as Number {
        return num(sum, "inq") + num(sum, "lt") + num(sum, "dt") + num(sum, "mb") + num(sum, "pl") + num(sum, "fm");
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
