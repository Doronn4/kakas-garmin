// The parts of the storage only the app itself uses. Without an annotation, so that neither the
// glance nor the background loads them: on the older watches the two share 28 KB (the glance
// there loads the background's code as well).
import Toybox.Application;
import Toybox.Lang;

module Saved {
    // The cable installer signs a watch in by writing a token into the app's settings file.
    // Opening the app moves it to Storage, replacing any older pairing, and clears the
    // setting so the token is not left where the USB cable can read it. Not from the
    // background: it may not write settings.
    function takeInstalled() as Void {
        var p = Application.Properties.getValue("PairToken");
        if (p instanceof String && p.length() > 0) {
            Application.Storage.setValue("token", p);
            Store.forget(); // it may be another account's
            Roll.forget();
            Application.Properties.setValue("PairToken", "");
        }
    }

    // The app's view: the full summary, updated by the background's lite one of the same day.
    // A lite one from a later day replaces it, as a full one would.
    //
    // Reading it from flash is slow and the screens ask for it on every draw, so it is kept in
    // memory until something new is saved: drop(). (The background is another process: what
    // it saves comes with onBackgroundData.)
    var _written = -1;      // `upd` of the summary in Storage, in minutes

    // A summary just fetched, for the app. Writing it takes the watch long enough to feel in a
    // scroll, and most fetches bring nothing new: those are only kept in memory, unless what is
    // written is getting old (the glance says so after an hour). Says whether it wrote.
    function keep(d as Dictionary, lite as Boolean, news as Boolean) as Boolean {
        var upd = Store.minutes(d.get("upd"));
        var age = upd - _written;
        var write = news || lite || _written < 0 || age < 0 || age >= 20;
        if (write) {
            Store.save(d, lite);
            _written = upd;
        }
        if (!lite) {
            // What load() would read back.
            Store.drop();
            Store._sum = d;
        }
        return write;
    }

    function summary() as Dictionary? {
        if (Store._sum == null) {
            Store._sum = load();
        }
        return Store._sum;
    }

    function load() as Dictionary? {
        var s = Application.Storage.getValue("sum");
        var l = Application.Storage.getValue("lite");
        if (!(l instanceof Dictionary)) {
            _written = s instanceof Dictionary ? Store.minutes(s.get("upd")) : -1;
            return s instanceof Dictionary ? s : null;
        }
        var a = Application.Storage.getValue("evs");
        if (a instanceof Dictionary && Store.sameDay(a, l)) {
            l.put("ev", Store.list(a, "ev"));
        }
        if (!(s instanceof Dictionary) || !Store.sameDay(s, l)) {
            return l;
        }
        // The locations are only in the full one.
        var full = Store.list(s, "ev");
        var ev = Store.list(l, "ev");
        for (var i = 0; i < ev.size(); i++) {
            var e = ev[i] as Array;
            var j = Store.find(full, e);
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

    function hidePrayers(hide as Boolean) as Void {
        Application.Storage.setValue("noPray", hide);
        Store._ev = null;
    }
}
