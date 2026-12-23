// The direct build's data source: the watch reads kakas.org's Supabase itself, with its own login
// (a refresh token compiled in by tools/direct.mjs, then rotated and kept in Storage), and builds
// the summary that server/src/watch.ts buildSummary() sends, with the same queries and rules, so
// every screen works the same in both builds. Read-only. Keep the two in step.
//
// It is the one place a Supabase refresh happens outside the server's Account object: see
// refresh() for how a single-use refresh token is kept from being used twice.
//
// Requests, in order (the background's lite fetch skips those marked full):
//   [token refresh, about once an hour]
//   profile and my arrays                     users (+ course_array_member)
//   my course's companies (full, then kept)   company            -> the server's sharedScope()
//   schedules                                 company (+ daily_schedule, team_schedule, personal_schedule)
//   [array schedules, if I am in an array]    array_schedule
//   deadlines and logistics                   company (+ task_deadline, logistics_task_assignment)
//   inquiries (+ forms, feedback: full)       company (+ inquiry, form, mashov)
//   polls                                     poll
//   messages (full)                           message
//   [feedback progress (full)]                rpc/my_mashov_progress
import Toybox.Application;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.PersistedContent;
import Toybox.System;
import Toybox.Time;
import Toybox.Time.Gregorian;

(:background)
class Direct {
    private const LOCK_SECONDS = 90;     // how long a refresh in flight keeps others from starting one
    private const SCAN = 600;            // characters of a message's HTML read, at most

    private var _done as Method;         // method(err as String?) as Void
    private var _lite as Boolean;        // the background's: today only, fewer lists
    private var _retried = false;        // a data call got 401 and the token was refreshed
    private var _refreshRetried = false; // a refresh got no answer and was sent again
    private var _uid = "";
    private var _company = "";
    private var _team = null;
    private var _arrays as Array<String> = [] as Array<String>;
    private var _scope = "";             // PostgREST `or` for rows shared with me (sharedScope)
    private var _sched = null;           // the schedules response, until array schedules join it
    private var _out = {} as Dictionary;
    private var _mashov as Array<Array> = [] as Array<Array>;  // active feedback forms, [id, title]
    private var _step = "";              // the request on its way, for error messages

    function initialize(lite as Boolean, done as Method) {
        _lite = lite;
        _done = done;
    }

    function start() as Void {
        // A simulator test build: a borrowed short-lived access token, so no real login is used up.
        if (Mode.TEST_ACCESS.length() > 0) {
            Application.Storage.setValue("access", Mode.TEST_ACCESS);
            Application.Storage.setValue("accessExp", Time.now().value() + 3000);
            Application.Storage.setValue("uid", Mode.TEST_UID);
            profile();
            return;
        }
        var exp = Application.Storage.getValue("accessExp");
        if (Application.Storage.getValue("access") == null || !(exp instanceof Number) || Time.now().value() > exp - 120) {
            refresh();
        } else {
            profile();
        }
    }

    // ---------- login ----------

    // The compiled-in token starts the chain once; after that the rotated one in Storage is used.
    // A refused token is marked dead and never sent again: reusing a used refresh token can make
    // Supabase end the whole session. Only a new build (a new seed) starts over.
    private function refreshToken() as String? {
        var seed = Mode.SEED;
        if (seed.length() > 0 && !seed.equals(Application.Storage.getValue("seedUsed"))) {
            Application.Storage.setValue("refresh", seed);
            Application.Storage.setValue("seedUsed", seed);
            Application.Storage.deleteValue("access");
            Application.Storage.deleteValue("rtDead");
            Application.Storage.deleteValue("rtLock");
            Store.forget();                              // nothing from an earlier login
            Application.Storage.deleteValue("scope");
        }
        if (Application.Storage.getValue("rtDead") == true) {
            return null;
        }
        var t = Application.Storage.getValue("refresh");
        return t instanceof String ? t : null;
    }

    // The background and the app are separate processes and may both want a new token: a lock in
    // Storage lets only one refresh be in flight. The other one waits for the next run.
    private function refresh() as Void {
        var rt = refreshToken();
        if (rt == null) {
            finish(Application.Storage.getValue("rtDead") == true ? "נדרשת התחברות מחדש (tools/direct.mjs)" : "חסרה התחברות: בנו עם tools/direct.mjs");
            return;
        }
        var lock = Application.Storage.getValue("rtLock");
        var now = Time.now().value();
        if (!_refreshRetried && lock instanceof Number && now - lock < LOCK_SECONDS) {
            finish("מתחבר ברקע, נסו שוב עוד רגע");
            return;
        }
        Application.Storage.setValue("rtLock", now);
        _step = "r";
        Communications.makeWebRequest(
            Mode.URL + "/auth/v1/token?grant_type=refresh_token",
            { "refresh_token" => rt },
            {
                :method => Communications.HTTP_REQUEST_METHOD_POST,
                :headers => { "apikey" => Mode.ANON, "Content-Type" => Communications.REQUEST_CONTENT_TYPE_JSON },
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
            },
            method(:onRefresh)
        );
    }

    function onRefresh(code as Number, data as Dictionary or String or ByteArray or PersistedContent.Iterator or Null) as Void {
        if (code == 200 && data instanceof Dictionary && data["refresh_token"] instanceof String) {
            // Keep the new token before anything else: the old one is used up now.
            Application.Storage.setValue("refresh", data["refresh_token"] as String);
            Application.Storage.setValue("access", data["access_token"] as String);
            var ttl = data["expires_in"];
            Application.Storage.setValue("accessExp", Time.now().value() + (ttl instanceof Number ? ttl : 3600));
            var user = data["user"];
            if (user instanceof Dictionary && user["id"] instanceof String) {
                Application.Storage.setValue("uid", user["id"] as String);
            }
            Application.Storage.deleteValue("rtLock");
            profile();
        } else if (code == 400 || code == 401) {
            Application.Storage.setValue("rtDead", true);
            Application.Storage.deleteValue("rtLock");
            finish("נדרשת התחברות מחדש (tools/direct.mjs)");
        } else if (code <= 0 && !_refreshRetried) {
            // No answer: Supabase may have rotated the token without us hearing. It accepts the
            // same token again for a few seconds, so ask again right away (lock kept).
            _refreshRetried = true;
            refresh();
        } else {
            Application.Storage.deleteValue("rtLock");
            finish(netError(code));
        }
    }

    // ---------- requests ----------

    // GET /rest/v1/<path>. `one`: the answer is a single row (the object Accept header), else a
    // list. Lists come as Arrays although the SDK's callback type does not name them.
    private function get(path as String, one as Boolean, cb as Method) as Void {
        var headers = {
            "apikey" => Mode.ANON,
            "Authorization" => "Bearer " + Application.Storage.getValue("access"),
            "Accept" => one ? "application/vnd.pgrst.object+json" : "application/json"
        } as Dictionary<String, String>;
        // The site sends the active company on every REST call, and its policies read it.
        if (_company.length() > 0) {
            headers.put("x-acting-company", _company);
        }
        Communications.makeWebRequest(Mode.URL + "/rest/v1/" + path, null,
            { :method => Communications.HTTP_REQUEST_METHOD_GET, :headers => headers, :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON },
            cb);
    }

    // A 401 on data means the access token was refused: get a new one once, and start over.
    private function retryAuth(code as Number) as Boolean {
        if (code == 401 && !_retried && Mode.TEST_ACCESS.length() == 0) {
            _retried = true;
            Application.Storage.deleteValue("access");
            refresh();
            return true;
        }
        return false;
    }

    // An answer to use: true, or the refresh has been finished with its error.
    private function ok(code as Number, data, list as Boolean) as Boolean {
        if (retryAuth(code)) {
            return false;
        }
        var good = code == 200 && (list ? (data as Object) instanceof Array : data instanceof Dictionary);
        if (!good) {
            finish(netError(code));
        }
        return good;
    }

    // ---------- profile and scope ----------

    private function profile() as Void {
        var uid = Application.Storage.getValue("uid");
        if (!(uid instanceof String)) {
            refresh();
            return;
        }
        _uid = uid;
        _step = "p";
        get("users?select=company_id,team,course_array_member(array_id)&id=eq." + uid, true, method(:onProfile));
    }

    function onProfile(code as Number, data as Dictionary or String or ByteArray or PersistedContent.Iterator or Null) as Void {
        if (!ok(code, data, false)) {
            return;
        }
        var d = data as Dictionary;
        if (!(d["company_id"] instanceof String)) {
            finish("המשתמש לא משויך לפלוגה בקקסיה");
            return;
        }
        _company = d["company_id"] as String;
        _team = d["team"] instanceof String ? d["team"] : null;
        _arrays = [] as Array<String>;
        var am = d["course_array_member"];
        if (am instanceof Array) {
            for (var i = 0; i < am.size(); i++) {
                var a = am[i];
                if (a instanceof Dictionary && a["array_id"] instanceof String) {
                    _arrays.add(a["array_id"] as String);
                }
            }
        }
        // The course's companies change rarely: asked on full fetches, kept for the background's.
        var kept = Application.Storage.getValue("scope");
        if (_lite && kept instanceof String && kept.find(_company) != null) {
            _scope = kept;
            schedules();
            return;
        }
        _step = "c";
        get("company?select=id,course_id,variant", false, method(:onCompanies));
    }

    // The server's sharedScope(): rows of my company, plus course-wide or array rows of the other
    // companies of my course (the site's rule for "my course").
    function onCompanies(code as Number, data as Dictionary or String or ByteArray or PersistedContent.Iterator or Null) as Void {
        if (!ok(code, data, true)) {
            return;
        }
        var all = data as Object as Array;
        var mine = null;
        for (var i = 0; i < all.size(); i++) {
            var c = all[i];
            if (c instanceof Dictionary && _company.equals(c["id"])) {
                mine = c;
            }
        }
        var others = "";
        if (mine != null) {
            var byCourse = (mine as Dictionary).hasKey("course_id");
            var course = (mine as Dictionary)["course_id"];
            var regular = !"kaksia".equals((mine as Dictionary)["variant"]);
            for (var i = 0; i < all.size(); i++) {
                var c = all[i];
                if (!(c instanceof Dictionary) || _company.equals(c["id"])) {
                    continue;
                }
                var same = byCourse ? (course != null && course.equals(c["course_id"])) : (regular && !"kaksia".equals(c["variant"]));
                if (same) {
                    others += (others.length() > 0 ? "," : "") + c["id"];
                }
            }
        }
        _scope = others.length() == 0 ? "(company_id.eq." + _company + ")" :
            "(company_id.eq." + _company + ",and(course_wide.eq.true,company_id.in.(" + others + ")),and(array_id.not.is.null,company_id.in.(" + others + ")))";
        Application.Storage.setValue("scope", _scope);
        schedules();
    }

    // ---------- schedules ----------

    private function schedules() as Void {
        // The site's schedules in one request: the company's, my team's and my own.
        var last = _lite ? Store.today() : day(1);
        var tables = ["daily_schedule", "team_schedule", "personal_schedule"];
        var sel = "";
        var flt = "";
        for (var i = 0; i < tables.size(); i++) {
            sel += (i > 0 ? "," : "") + tables[i] + "(date,events)";
            flt += "&" + tables[i] + ".date=gte." + Store.today() + "&" + tables[i] + ".date=lte." + last;
        }
        flt += "&team_schedule.team=eq." + (_team != null ? _team : "none") + "&personal_schedule.user_id=eq." + _uid;
        _step = "s";
        get("company?select=" + sel + "&id=eq." + _company + flt, true, method(:onSchedule));
    }

    function onSchedule(code as Number, data as Dictionary or String or ByteArray or PersistedContent.Iterator or Null) as Void {
        if (!ok(code, data, false)) {
            return;
        }
        _sched = data;
        if (_arrays.size() == 0) {
            buildEvents([]);
            return;
        }
        var ids = "";
        for (var i = 0; i < _arrays.size(); i++) {
            ids += (i > 0 ? "," : "") + _arrays[i];
        }
        _step = "a";
        get("array_schedule?select=date,events&array_id=in.(" + ids + ")&date=gte." + Store.today() + "&date=lte." + (_lite ? Store.today() : day(1)),
            false, method(:onArrays));
    }

    function onArrays(code as Number, data as Dictionary or String or ByteArray or PersistedContent.Iterator or Null) as Void {
        if (!ok(code, data, true)) {
            return;
        }
        buildEvents(data as Object as Array);
    }

    private function buildEvents(arrays as Array) as Void {
        var s = _sched as Dictionary;
        _out.put("v", 1);
        _out.put("day", Store.today());
        _out.put("upd", hhmm(Store.nowMinutes()));
        _out.put("ev", events(s, arrays, Store.today()));
        if (!_lite) {
            _out.put("ev2", events(s, arrays, day(1)));
        }
        _sched = null;
        tasks();
    }

    // ---------- deadlines and logistics ----------

    private function tasks() as Void {
        _step = "t";
        get("company?select=task_deadline(id,title,due_date,team,task_status(status)),logistics_task_assignment(status,logistics_task(title,task_date,time_start,due_date))" +
            "&id=eq." + _company +
            "&task_deadline.due_date=gte." + day(-7) + "&task_deadline.order=due_date.asc&task_deadline.limit=50&task_deadline.task_status.user_id=eq." + _uid +
            "&logistics_task_assignment.status=eq.pending&logistics_task_assignment.limit=100",
            true, method(:onTasks));
    }

    function onTasks(code as Number, data as Dictionary or String or ByteArray or PersistedContent.Iterator or Null) as Void {
        if (!ok(code, data, false)) {
            return;
        }
        var d = data as Dictionary;
        // Deadlines of my team (or of everyone) not marked done, by due date: [DD.MM, title].
        var dtl = [];
        var n = 0;
        var td = d["task_deadline"];
        if (td instanceof Array) {
            for (var i = 0; i < td.size(); i++) {
                var t = td[i];
                if (!(t instanceof Dictionary) || !(t["due_date"] instanceof String)) {
                    continue;
                }
                if (t["team"] != null && _team != null && !_team.equals(t["team"])) {
                    continue;
                }
                if (isDone(t["task_status"])) {
                    continue;
                }
                n++;
                if (dtl.size() < (_lite ? 3 : 8)) {
                    var due = t["due_date"] as String;
                    dtl.add([due.substring(8, 10) + "." + due.substring(5, 7), line(t["title"], 48)]);
                }
            }
        }
        _out.put("dt", n);
        _out.put("dtl", dtl);

        // Logistics, as the server sends them: by date, [DD.MM, HH:MM, title].
        var lt = [] as Array;
        var la = d["logistics_task_assignment"];
        if (la instanceof Array) {
            for (var i = 0; i < la.size(); i++) {
                var a = la[i];
                var t = a instanceof Dictionary ? a["logistics_task"] : null;
                if (!(t instanceof Dictionary)) {
                    continue;
                }
                var date = t["task_date"] instanceof String ? t["task_date"] as String : (t["due_date"] instanceof String ? t["due_date"] as String : "9999");
                lt = insert(lt, [date, t["task_date"] instanceof String, t["time_start"], t["title"]], 0);
            }
        }
        var ltl = [];
        for (var i = 0; i < lt.size() && i < (_lite ? 3 : 8); i++) {
            var t = lt[i] as Array;
            var date = t[0] as String;
            ltl.add([t[1] == true ? date.substring(8, 10) + "." + date.substring(5, 7) : "", hhmm5(t[2]), line(t[3], 48)]);
        }
        _out.put("lt", lt.size());
        _out.put("ltl", ltl);
        lists();
    }

    // ---------- inquiries, forms, feedback, polls, messages ----------

    private function lists() as Void {
        var sel = "inquiry(last_activity_at,last_activity_user_id,inquiry_read(last_read_at))";
        var flt = "&inquiry.inquiry_read.user_id=eq." + _uid + "&inquiry.order=last_activity_at.desc&inquiry.limit=200";
        if (!_lite) {
            sel += ",form(title,closes_at,form_response(id)),mashov(id,title)";
            flt += "&form.form_response.user_id=eq." + _uid + "&form.order=created_at.desc&form.limit=100" +
                "&mashov.is_active=eq.true&mashov.order=created_at.desc&mashov.limit=20";
        }
        _step = "l";
        get("company?select=" + sel + "&id=eq." + _company + flt, true, method(:onLists));
    }

    function onLists(code as Number, data as Dictionary or String or ByteArray or PersistedContent.Iterator or Null) as Void {
        if (!ok(code, data, false)) {
            return;
        }
        var d = data as Dictionary;
        // Inquiries with activity by someone else since I last read them.
        var unread = 0;
        var iq = d["inquiry"];
        if (iq instanceof Array) {
            for (var i = 0; i < iq.size(); i++) {
                var q = iq[i];
                if (!(q instanceof Dictionary) || _uid.equals(q["last_activity_user_id"]) || !(q["last_activity_at"] instanceof String)) {
                    continue;
                }
                var reads = q["inquiry_read"];
                var read = reads instanceof Array && reads.size() > 0 && reads[0] instanceof Dictionary ? (reads[0] as Dictionary)["last_read_at"] : null;
                if (!(read instanceof String) || isoKey(q["last_activity_at"] as String) > isoKey(read as String)) {
                    unread++;
                }
            }
        }
        _out.put("inq", unread);

        if (!_lite) {
            // Forms I have not answered that are still open.
            var fml = [];
            var n = 0;
            var fs = d["form"];
            var now = isoKey(isoNow());
            if (fs instanceof Array) {
                for (var i = 0; i < fs.size(); i++) {
                    var f = fs[i];
                    if (!(f instanceof Dictionary) || count(f["form_response"]) > 0) {
                        continue;
                    }
                    if (f["closes_at"] instanceof String && isoKey(f["closes_at"] as String) <= now) {
                        continue;
                    }
                    n++;
                    if (fml.size() < 5) {
                        fml.add(line(f["title"], 60));
                    }
                }
            }
            _out.put("fm", n);
            _out.put("fml", fml);
            // Active feedback forms; whether I finished each is asked last.
            _mashov = [] as Array<Array>;
            var mb = d["mashov"];
            if (mb instanceof Array) {
                for (var i = 0; i < mb.size(); i++) {
                    var m = mb[i];
                    if (m instanceof Dictionary && m["id"] instanceof String) {
                        _mashov.add([m["id"], line(m["title"], 60)]);
                    }
                }
            }
        }
        _step = "v";
        get("poll?select=id,title,poll_vote(id)&or=" + _scope + "&is_completed=eq.false&poll_vote.voter_id=eq." + _uid +
            "&order=created_at.desc&limit=30", false, method(:onPolls));
    }

    // Polls shared with me that I have not voted in.
    function onPolls(code as Number, data as Dictionary or String or ByteArray or PersistedContent.Iterator or Null) as Void {
        if (!ok(code, data, true)) {
            return;
        }
        var ps = data as Object as Array;
        var pll = [];
        var n = 0;
        for (var i = 0; i < ps.size(); i++) {
            var p = ps[i];
            if (p instanceof Dictionary && count(p["poll_vote"]) == 0) {
                n++;
                if (pll.size() < 5) {
                    pll.add(line(p["title"], 60));
                }
            }
        }
        _out.put("pl", n);
        if (_lite) {
            finish(null);
            return;
        }
        _out.put("pll", pll);
        _step = "m";
        get("message?select=title,content&or=" + _scope + "&or=(expires_at.is.null,expires_at.gt." + isoNow() + ")" +
            "&is_hidden=eq.false&order=created_at.desc&limit=5", false, method(:onMessages));
    }

    function onMessages(code as Number, data as Dictionary or String or ByteArray or PersistedContent.Iterator or Null) as Void {
        if (!ok(code, data, true)) {
            return;
        }
        var ms = data as Object as Array;
        var msg = [];
        for (var i = 0; i < ms.size(); i++) {
            var m = ms[i];
            if (m instanceof Dictionary) {
                msg.add([line(m["title"], 60), line(m["content"], 160)]);
            }
        }
        _out.put("msg", msg);
        progress();
    }

    // The site's own check, a database function: [{mashov_id, complete}, ...].
    private function progress() as Void {
        if (_mashov.size() == 0) {
            _out.put("mb", 0);
            _out.put("mbl", []);
            finish(null);
            return;
        }
        var ids = [];
        for (var i = 0; i < _mashov.size(); i++) {
            var m = _mashov[i];
            ids.add(m[0]);
        }
        _step = "f";
        Communications.makeWebRequest(
            Mode.URL + "/rest/v1/rpc/my_mashov_progress",
            { "p_mashov_ids" => ids },
            {
                :method => Communications.HTTP_REQUEST_METHOD_POST,
                :headers => {
                    "apikey" => Mode.ANON,
                    "Authorization" => "Bearer " + Application.Storage.getValue("access"),
                    "Content-Type" => Communications.REQUEST_CONTENT_TYPE_JSON,
                    "x-acting-company" => _company
                },
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
            },
            method(:onProgress)
        );
    }

    // Feedback forms I have not finished. If this fails, the count is left out (as on the server).
    function onProgress(code as Number, data as Dictionary or String or ByteArray or PersistedContent.Iterator or Null) as Void {
        var list = data as Object;
        if (code == 200 && list instanceof Array) {
            var done = {} as Dictionary;
            for (var i = 0; i < list.size(); i++) {
                var p = list[i];
                if (p instanceof Dictionary && p["complete"] == true) {
                    done.put(p["mashov_id"], true);
                }
            }
            var mbl = [];
            var n = 0;
            for (var i = 0; i < _mashov.size(); i++) {
                var m = _mashov[i];
                if (!done.hasKey(m[0])) {
                    n++;
                    if (mbl.size() < 5) {
                        mbl.add(m[1]);
                    }
                }
            }
            _out.put("mb", n);
            _out.put("mbl", mbl);
        } else {
            System.println("mashov progress: " + code);
        }
        _mashov = [] as Array<Array>;
        finish(null);
    }

    // ---------- the summary's pieces ----------

    // A day's events as the site shows them (the server's eventsFor()): my personal schedule for
    // the day, if it has a row, replaces the company's, team's and arrays'. Hidden ones dropped,
    // by start time, exact repeats dropped. [start, end, title, location, kind]. The lite list is
    // the next events only (what is over is left out), as on the server.
    private function events(s as Dictionary, arrays as Array, date as String) as Array {
        var own = null;
        var ps = s["personal_schedule"];
        if (ps instanceof Array) {
            for (var i = 0; i < ps.size(); i++) {
                var r = ps[i];
                if (r instanceof Dictionary && date.equals(r["date"]) && r["events"] instanceof Array) {
                    own = r["events"];
                    break;
                }
            }
        }
        var rows = own != null ? own as Array : rowsOn(s["daily_schedule"], date);
        if (own == null) {
            rows.addAll(rowsOn(s["team_schedule"], date));
            rows.addAll(rowsOn(arrays, date));
        }
        var max = _lite ? 12 : 30;
        var now = Store.nowMinutes();
        var live = _lite && date.equals(Store.today());
        var out = [] as Array;
        for (var i = 0; i < rows.size(); i++) {
            var e = rows[i];
            if (!(e instanceof Dictionary) || e["hidden"] == true) {
                continue;
            }
            var ev = [hhmm5(e["time_start"]), hhmm5(e["time_end"]), line(e["title"], 48), _lite ? "" : line(e["location"], 32), kind(e["category"])];
            if (live && Store.isOver(ev, now)) {
                continue;
            }
            if (!seen(out, ev)) {
                out = insert(out, ev, 0);
            }
        }
        return out.size() > max ? out.slice(0, max) : out;
    }

    // The server's kind(): one letter from the category (see watch.ts).
    private function kind(c) as String {
        if (!(c instanceof String)) {
            return "";
        }
        if (c.find("הפסק") != null) { return "b"; }
        if (c.find("ארוחות") != null || c.find("תפילות") != null) { return "m"; }
        if (c.find("אקדמיה") != null) { return "a"; }
        if (c.find("צוותי") != null) { return "t"; }
        if (c.find("פלוגתי") != null) { return "c"; }
        if (c.find("ל\"ע") != null || c.find("ל.ע") != null) { return "l"; }
        if (c.find("שגרה") != null) { return "r"; }
        return "";
    }

    private function seen(out as Array, ev as Array) as Boolean {
        for (var j = 0; j < out.size(); j++) {
            var o = out[j] as Array;
            if ((ev[0] as String).equals(o[0]) && (ev[1] as String).equals(o[1]) && (ev[2] as String).equals(o[2])) {
                return true;
            }
        }
        return false;
    }

    // The events of every row of `rows` dated `date`.
    private function rowsOn(rows, date as String) as Array {
        var out = [];
        if (rows instanceof Array) {
            for (var i = 0; i < rows.size(); i++) {
                var r = rows[i];
                if (r instanceof Dictionary && date.equals(r["date"]) && r["events"] instanceof Array) {
                    out.addAll(r["events"] as Array);
                }
            }
        }
        return out;
    }

    private function isDone(st) as Boolean {
        if (st instanceof Array) {
            for (var i = 0; i < st.size(); i++) {
                var s = st[i];
                if (s instanceof Dictionary && "done".equals(s["status"])) {
                    return true;
                }
            }
        }
        return false;
    }

    private function count(v) as Number {
        return v instanceof Array ? v.size() : 0;
    }

    // ---------- helpers ----------

    // A copy of `arr` with `item` put after the items whose String at `idx` is not greater.
    private function insert(arr as Array, item as Array, idx as Number) as Array {
        var key = item[idx] as String;
        var pos = arr.size();
        for (var i = 0; i < arr.size(); i++) {
            if (before(key, (arr[i] as Array)[idx] as String)) {
                pos = i;
                break;
            }
        }
        var res = arr.slice(0, pos);
        res.add(item);
        res.addAll(arr.slice(pos, null));
        return res;
    }

    // a < b, by character codes ("" first), like the server's localeCompare on these strings.
    private function before(a as String, b as String) as Boolean {
        var x = a.toCharArray();
        var y = b.toCharArray();
        for (var i = 0; i < x.size() && i < y.size(); i++) {
            if (x[i] != y[i]) {
                return x[i].toNumber() < y[i].toNumber();
            }
        }
        return x.size() < y.size();
    }

    private function day(offset as Number) as String {
        var i = Gregorian.info(Time.now().add(new Time.Duration(offset * 86400)), Time.FORMAT_SHORT);
        return Lang.format("$1$-$2$-$3$", [i.year, (i.month as Number).format("%02d"), (i.day as Number).format("%02d")]);
    }

    private function hhmm(m as Number) as String {
        return (m / 60).format("%02d") + ":" + (m % 60).format("%02d");
    }

    // "08:30:00" to "08:30"; anything else to "".
    private function hhmm5(v) as String {
        return v instanceof String && (v as String).length() >= 5 ? (v as String).substring(0, 5) : "";
    }

    // "2026-12-21T14:05..." to 202612211405, comparable. UTC on both sides of each comparison.
    private function isoKey(s as String) as Long {
        if (s.length() < 16) {
            return 0l;
        }
        var n = (s.substring(0, 4) + s.substring(5, 7) + s.substring(8, 10) + s.substring(11, 13) + s.substring(14, 16)).toLong();
        return n == null ? 0l : n;
    }

    private function isoNow() as String {
        var i = Gregorian.utcInfo(Time.now(), Time.FORMAT_SHORT);
        return (i.year as Number).format("%04d") + "-" + (i.month as Number).format("%02d") + "-" + (i.day as Number).format("%02d") +
            "T" + (i.hour as Number).format("%02d") + ":" + (i.min as Number).format("%02d") + ":00";
    }

    // The server's oneLine(plain(v), max): tags dropped, entities decoded (named and numeric),
    // links as "(קישור)", emoji dropped, white space collapsed, an ellipsis if cut. Reads at most
    // SCAN characters, since per-character work is what trips the watchdog.
    private function line(v, max as Number) as String {
        if (!(v instanceof String)) {
            return "";
        }
        var src = v as String;
        if (src.length() > SCAN) {
            src = src.substring(0, SCAN);
        }
        var c = src.toCharArray();
        var out = "";
        var i = 0;
        var cut = false;
        while (i < c.size()) {
            if (out.length() >= max) {
                cut = true;
                break;
            }
            var ch = c[i];
            var n = ch.toNumber();
            if (ch == '<') {
                while (i < c.size() && c[i] != '>') {
                    i++;
                }
                out = space(out);
                i++;
                continue;
            }
            if (ch == '&') {
                var j = i + 1;
                var ent = "";
                while (j < c.size() && j < i + 10 && c[j] != ';') {
                    ent += c[j];
                    j++;
                }
                if (j < c.size() && c[j] == ';') {
                    out += entity(ent);
                    i = j + 1;
                    continue;
                }
            }
            if ((ch == 'h' || ch == 'w') && link(c, i)) {
                while (i < c.size() && c[i] != ' ' && c[i] != '<' && c[i] != '\n' && c[i] != '"') {
                    i++;
                }
                out = space(out) + "(קישור)";
                continue;
            }
            if (ch == '\n' || ch == '\r' || ch == '\t' || ch == ' ' || n == 0xA0) {
                out = space(out);
            } else if (!(n >= 0x2100 || n == 0x200D || (n >= 0xFE00 && n <= 0xFE0F) || (n >= 0x1F000))) {
                out += ch;
            }
            i++;
        }
        out = trim(out);
        if (cut || src.length() < (v as String).length()) {
            return trim(out.length() > max - 1 ? out.substring(0, max - 1) : out) + "…";
        }
        return out;
    }

    // "http://", "https://" or "www." at `i`.
    private function link(c as Array<Char>, i as Number) as Boolean {
        var s = "";
        for (var k = i; k < c.size() && k < i + 8; k++) {
            s += c[k];
        }
        return s.find("http://") == 0 || s.find("https://") == 0 || s.find("www.") == 0;
    }

    // An HTML entity's text: amp, lt, gt, quot, apos, nbsp, #nn and #xHH.
    private function entity(e as String) as String {
        if (e.length() > 1 && e.substring(0, 1).equals("#")) {
            var hex = e.substring(1, 2).equals("x") || e.substring(1, 2).equals("X");
            var n = (hex ? e.substring(2, e.length()) : e.substring(1, e.length())).toNumberWithBase(hex ? 16 : 10);
            return n != null && n > 0 && n < 0x2100 ? (n as Number).toChar().toString() : "";
        }
        var names = { "amp" => "&", "lt" => "<", "gt" => ">", "quot" => "\"", "apos" => "'", "nbsp" => " " };
        var t = names[e.toLower()];
        return t instanceof String ? t : "";
    }

    // `s` ending in one space (none at the start).
    private function space(s as String) as String {
        return s.length() == 0 || s.substring(s.length() - 1, s.length()).equals(" ") ? s : s + " ";
    }

    private function trim(s as String) as String {
        while (s.length() > 0 && s.substring(0, 1).equals(" ")) {
            s = s.substring(1, s.length());
        }
        while (s.length() > 0 && s.substring(s.length() - 1, s.length()).equals(" ")) {
            s = s.substring(0, s.length() - 1);
        }
        return s;
    }

    private function netError(code as Number) as String {
        if (code == Communications.BLE_CONNECTION_UNAVAILABLE || code == -2) {
            return "אין חיבור לטלפון. בדקו שאפליקציית Garmin Connect פתוחה ושה-Bluetooth פעיל.";
        }
        if (code == Communications.NETWORK_REQUEST_TIMED_OUT) {
            return "הקקסיה לא ענתה בזמן. נסו שוב.";
        }
        // Short, so the home screen shows it whole: the code and the step (see the request list).
        return "שגיאה " + code + " " + _step;
    }

    private function finish(err as String?) as Void {
        if (err == null) {
            Store.save(_out, _lite);
        }
        System.println(Store.today() + " " + hhmm(Store.nowMinutes()) + " direct " + (_lite ? "lite " : "") + (err == null ? "ok" : "ERR " + err) +
            " | ev " + Store.list(_out, "ev").size() + " ev2 " + Store.list(_out, "ev2").size() + " msg " + Store.list(_out, "msg").size() +
            " pl " + Store.num(_out, "pl") + " fm " + Store.num(_out, "fm") + " mb " + Store.num(_out, "mb") + " inq " + Store.num(_out, "inq") +
            " dt " + Store.num(_out, "dt") + " lt " + Store.num(_out, "lt"));
        _out = {};
        _done.invoke(err);
    }
}
