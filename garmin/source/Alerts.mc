// Alerts before events and the morning brief. They come from the background run: the watch
// buzzes and asks whether to open the app, with a line like "Event at 10:00, in 5 min".
// The Venu 2 has no notifications API, so this is Background.requestApplicationWake. Its
// prompt is in the system font, which has no Hebrew: the event's name shows in the app.
// The next background run is set for just before the next alert (or the brief), or for the
// next fetch, whichever comes first. If the user set to fetch less often than every 15 minutes, a
// run for an alert does not fetch.
import Toybox.Application;
import Toybox.Background;
import Toybox.Lang;
import Toybox.Time;

(:background)
module Alerts {
    const BRIEF_BEFORE = 40;   // minutes before the day's first event
    const MIN_GAP = 5;         // the system runs the background at most every 5 minutes
    const NEVER = 99999;       // minutes: no run to set

    // At the end of a background run, after the summary is saved.
    function run() as Void {
        var msg = due();
        scheduleNext();
        if (msg != null && (Background has :requestApplicationWake)) {
            Background.requestApplicationWake(msg);
        }
    }

    // The brief or an alert to show now, or null. Each is shown once.
    function due() as String? {
        var sum = Application.Storage.getValue("evs");   // the full summary may not fit here
        var today = Store.today();
        if (!(sum instanceof Dictionary) || !today.equals(sum.get("day"))) {
            return null;
        }
        var ev = Store.events(sum);
        var now = Store.nowMinutes();
        var skip = Store.skipOn();
        var first = Store.firstReal(ev, skip);
        if (Store.briefOn() && first != null && !today.equals(Application.Storage.getValue("briefDone"))) {
            var start = Store.minutes(first[0]);
            if (now >= start - BRIEF_BEFORE && now < start) {
                Application.Storage.setValue("briefDone", today);
                return "Good morning! First event: " + first[0];
            }
        }
        var lead = Store.alertLead();
        if (lead > 0) {
            var done = alerted(today);
            for (var i = 0; i < ev.size(); i++) {
                var e = ev[i] as Array;
                var until = Store.minutes(e[0]) - now;
                if (until < 0 || until > lead + 2 || (skip && Store.filler(e)) || Store.find(done, e) >= 0) {
                    continue;
                }
                done.add([e[0], "", e[2]]);
                Application.Storage.setValue("alerted", { "day" => today, "ev" => done });
                return "Event at " + e[0] + (until == 0 ? ", now" : ", in " + until + " min");
            }
        }
        return null;
    }

    // Today's events already alerted, as [start, "", title] for Store.find().
    function alerted(today as String) as Array {
        var a = Application.Storage.getValue("alerted");
        return a instanceof Dictionary && today.equals(a.get("day")) ? Store.list(a, "ev") : [];
    }

    // The glance has only the day's next few events, as of the last fetch. When a run does not
    // fetch, brings them up to date from the whole day's.
    function renewGlance() as Void {
        var g = Store.glance();
        var a = Application.Storage.getValue("evs");
        if (g != null && a instanceof Dictionary && Store.sameDay(a, g)) {
            Application.Storage.setValue("gl", Store.glanceOf(g, null, Store.list(a, "ev")));
        }
    }

    // Minutes until it is time to fetch: 0 for now, NEVER if only by hand. At 15 minutes every
    // run fetches, also one that is for an alert. A few minutes early counts as on time, so
    // that a run is not followed by another just for the fetch.
    function untilFetch() as Number {
        var every = Store.every();
        if (every == 0) {
            return NEVER;
        }
        var got = Application.Storage.getValue("got");
        if (every <= Store.REFRESH || !(got instanceof Number)) {
            return 0;
        }
        var left = every - (Time.now().value() - got) / 60;
        return left <= MIN_GAP || left > every ? 0 : left;     // more: the clock was set back
    }

    // While a roll call waits for the phone (RollSend): every 5 minutes, enough for the alerts
    // too. The older watches do not send one from the background.
    (:fullcolor)
    function often() as Boolean {
        if (!RollSend.waiting()) {
            return false;
        }
        Background.registerForTemporalEvent(new Time.Duration(MIN_GAP * 60));
        return true;
    }

    (:fewcolor)
    function often() as Boolean {
        return false;
    }

    // Sets the next background run. The app calls this too, so an earlier run that is already
    // set is kept.
    function scheduleNext() as Void {
        if (!Store.linked() || often()) {
            return;
        }
        var lead = Store.alertLead();
        var brief = Store.briefOn();
        var left = untilFetch();
        if (lead == 0 && !brief && Store.every() == Store.REFRESH) {
            // Nothing to time: every 15 minutes, as before alerts existed.
            Background.registerForTemporalEvent(new Time.Duration(Store.REFRESH * 60));
            return;
        }
        var now = Store.nowMinutes();
        // The soonest run the system allows: 5 minutes after the last one, and not before now.
        var day0 = Time.today().value();
        var soonest = now + 1;
        var last = Background.getLastTemporalEventTime();
        if (last != null) {
            var m = (last.value() - day0 + MIN_GAP * 60 + 59) / 60;
            if (m > soonest) {
                soonest = m;
            }
        }
        // If it is time to fetch, this run or the app is about to: should that fail, the next try
        // is in 15 minutes.
        var next = left == NEVER ? NEVER : now + (left == 0 ? Store.REFRESH : left);
        if (next < soonest) {
            next = soonest;
        }
        var sum = Application.Storage.getValue("evs");   // the full summary may not fit here
        var today = Store.today();
        if (sum instanceof Dictionary && today.equals(sum.get("day"))) {
            var ev = Store.events(sum);
            var skip = Store.skipOn();
            if (lead > 0) {
                var done = alerted(today);
                for (var i = 0; i < ev.size(); i++) {
                    var e = ev[i] as Array;
                    if (!(skip && Store.filler(e)) && Store.find(done, e) < 0) {
                        next = earlier(next, Store.minutes(e[0]), lead, soonest);
                    }
                }
            }
            var first = Store.firstReal(ev, skip);
            if (brief && first != null && !today.equals(Application.Storage.getValue("briefDone"))) {
                next = earlier(next, Store.minutes(first[0]), BRIEF_BEFORE, soonest);
            }
        }
        if (next == NEVER) {
            Background.deleteTemporalEvent();
            return;
        }
        var at = new Time.Moment(day0 + next * 60);
        var set = Background.getTemporalEventRegisteredTime();
        // When the time to fetch is known, an earlier run is only a leftover: replace it.
        if (left == 0 && set instanceof Time.Moment && set.value() > Time.now().value() && set.value() <= at.value()) {
            return;
        }
        try {
            Background.registerForTemporalEvent(at);
        } catch (e) {
            // Refused (too soon after the last run): every 15 minutes, as without alerts.
            Background.registerForTemporalEvent(new Time.Duration(Store.REFRESH * 60));
        }
    }

    // `next`, or a run `before` minutes ahead of `start` if that is sooner. A run that would be
    // sooner than the system allows is pushed to `soonest`, as long as that is still before the
    // start.
    function earlier(next as Number, start as Number, before as Number, soonest as Number) as Number {
        if (start < 0) {
            return next;
        }
        var t = start - before;
        if (t < soonest) {
            t = soonest;
        }
        return t <= start && t < next ? t : next;
    }
}
