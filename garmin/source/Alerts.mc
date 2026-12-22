// Alerts before events and the morning brief. They come from the background run: the watch
// buzzes and asks whether to open the app, with a line like "Event at 10:00, in 5 min".
// The Venu 2 has no notifications API, so this is Background.requestApplicationWake. Its
// prompt is in the system font. Where that has Hebrew ("sysHeb", see Look) it names the event;
// elsewhere it is in English, and the event's name shows in the app.
// The next background run is set for just before the next alert (or the brief), or in 15
// minutes, whichever comes first.
import Toybox.Application;
import Toybox.Background;
import Toybox.Lang;
import Toybox.Time;

(:background)
module Alerts {
    const BRIEF_BEFORE = 40;   // minutes before the day's first event
    const MIN_GAP = 5;         // the system runs the background at most every 5 minutes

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
        var ev = Store.list(sum, "ev");
        var now = Store.nowMinutes();
        var skip = Store.skipOn();
        var first = Store.firstReal(ev, skip);
        if (Store.briefOn() && first != null && !today.equals(Application.Storage.getValue("briefDone"))) {
            var start = Store.minutes(first[0]);
            if (now >= start - BRIEF_BEFORE && now < start) {
                Application.Storage.setValue("briefDone", today);
                return hebrew() ? "בוקר טוב · " + first[0] + " " + first[2] : "Good morning! First event: " + first[0];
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
                if (hebrew()) {
                    return (until == 0 ? "מתחיל עכשיו: " : "בעוד " + until + " דק׳: ") + e[2];
                }
                return "Event at " + e[0] + (until == 0 ? ", now" : ", in " + until + " min");
            }
        }
        return null;
    }

    function hebrew() as Boolean {
        return Application.Storage.getValue("sysHeb") == true;
    }

    // Today's events already alerted, as [start, "", title] for Store.find().
    function alerted(today as String) as Array {
        var a = Application.Storage.getValue("alerted");
        return a instanceof Dictionary && today.equals(a.get("day")) ? Store.list(a, "ev") : [];
    }

    // Sets the next background run. The app calls this too, so an earlier run that is already
    // set is kept.
    function scheduleNext() as Void {
        if (!Store.linked()) {
            return;
        }
        var lead = Store.alertLead();
        var brief = Store.briefOn();
        if (lead == 0 && !brief) {
            // Nothing to time: every 15 minutes, as before alerts existed.
            Background.registerForTemporalEvent(new Time.Duration(Store.REFRESH_SECONDS));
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
        var next = now + Store.REFRESH_SECONDS / 60;
        if (next < soonest) {
            next = soonest;
        }
        var sum = Application.Storage.getValue("evs");   // the full summary may not fit here
        var today = Store.today();
        if (sum instanceof Dictionary && today.equals(sum.get("day"))) {
            var ev = Store.list(sum, "ev");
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
        var at = new Time.Moment(day0 + next * 60);
        var set = Background.getTemporalEventRegisteredTime();
        if (set instanceof Time.Moment && set.value() > Time.now().value() && set.value() <= at.value()) {
            return;
        }
        try {
            Background.registerForTemporalEvent(at);
        } catch (e) {
            // Refused (too soon after the last run): every 15 minutes, as without alerts.
            Background.registerForTemporalEvent(new Time.Duration(Store.REFRESH_SECONDS));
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
