// The direct build's data source: the watch reads kakas.org's Supabase itself, with its own login
// (a refresh token compiled in by tools/direct.mjs, then rotated and kept in Storage), and builds
// the same summary the server's /watch/summary sends (see server/src/watch.ts), so every screen
// works the same in both builds. Read-only.
//
// Requests: [token refresh, about once an hour] + profile + schedules + tasks; the full (not lite)
// fetch adds one more for messages, polls, forms, feedback and inquiries. Each answer is one JSON
// object (Accept: application/vnd.pgrst.object+json), several tables embedded under `company`.
import Toybox.Application;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.PersistedContent;
import Toybox.StringUtil;
import Toybox.System;
import Toybox.Time;
import Toybox.Time.Gregorian;

(:background)
class Direct {
    private var _done as Method;     // method(err as String?) as Void
    private var _lite as Boolean;    // the background's: today only, no lists
    private var _retried = false;
    private var _uid = "";
    private var _company = "";
    private var _team = null;
    private var _out = {} as Dictionary;
    private var _mashov as Array<Array> = [] as Array<Array>;    // active feedback forms, [id, title], waiting for my progress
    private var _step = "";         // the request on its way, for error messages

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
    private function refreshToken() as String? {
        var seed = Mode.SEED;
        if (seed.length() > 0 && !seed.equals(Application.Storage.getValue("seedUsed"))) {
            Application.Storage.setValue("refresh", seed);
            Application.Storage.setValue("seedUsed", seed);
            Application.Storage.deleteValue("access");
            Application.Storage.deleteValue("sum");      // nothing from an earlier login
        }
        var t = Application.Storage.getValue("refresh");
        return t instanceof String ? t : null;
    }

    private function refresh() as Void {
        var rt = refreshToken();
        if (rt == null) {
            finish("חסרה התחברות: בנו מחדש עם tools/direct.mjs");
            return;
        }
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

    function onRefresh(code as Number, data as Dictionary or String or Null) as Void {
        if (code == 200 && data instanceof Dictionary && data["refresh_token"] instanceof String) {
            // Supabase rotates refresh tokens: keep the new one before anything else.
            Application.Storage.setValue("refresh", data["refresh_token"] as String);
            Application.Storage.setValue("access", data["access_token"] as String);
            var ttl = data["expires_in"];
            Application.Storage.setValue("accessExp", Time.now().value() + (ttl instanceof Number ? ttl : 3600));
            var user = data["user"];
            if (user instanceof Dictionary && user["id"] instanceof String) {
                Application.Storage.setValue("uid", user["id"] as String);
            }
            profile();
        } else if (code == 400 || code == 401) {
            finish("נדרשת התחברות מחדש (tools/direct.mjs)");
        } else {
            finish(netError(code));
        }
    }

    // ---------- data ----------

    private function get(path as String, cb as Method) as Void {
        Communications.makeWebRequest(
            Mode.URL + "/rest/v1/" + path,
            null,
            {
                :method => Communications.HTTP_REQUEST_METHOD_GET,
                :headers => {
                    "apikey" => Mode.ANON,
                    "Authorization" => "Bearer " + Application.Storage.getValue("access"),
                    "Accept" => "application/vnd.pgrst.object+json"
                },
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
            },
            cb
        );
    }

    // A 401 on data means the access token was refused: get a new one once, and start over.
    private function retryAuth(code as Number) as Boolean {
        if (code == 401 && !_retried) {
            _retried = true;
            Application.Storage.deleteValue("access");
            refresh();
            return true;
        }
        return false;
    }

    private function profile() as Void {
        var uid = Application.Storage.getValue("uid");
        if (!(uid instanceof String)) {
            refresh();
            return;
        }
        _uid = uid;
        _step = "p";
        get("users?select=company_id,team&id=eq." + uid, method(:onProfile));
    }

    function onProfile(code as Number, data as Dictionary or String or Null) as Void {
        if (retryAuth(code)) {
            return;
        }
        if (code != 200 || !(data instanceof Dictionary) || !(data["company_id"] instanceof String)) {
            finish(netError(code));
            return;
        }
        _company = data["company_id"] as String;
        _team = data["team"] instanceof String ? data["team"] : null;
        // The site's three schedules in one request: the company's, my team's and my own.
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
        get("company?select=" + sel + "&id=eq." + _company + flt, method(:onSchedule));
    }

    function onSchedule(code as Number, data as Dictionary or String or Null) as Void {
        if (retryAuth(code)) {
            return;
        }
        if (code != 200 || !(data instanceof Dictionary)) {
            finish(netError(code));
            return;
        }
        _out.put("v", 1);
        _out.put("day", Store.today());
        _out.put("upd", hhmm(Store.nowMinutes()));
        _out.put("ev", events(data, Store.today()));
        if (!_lite) {
            _out.put("ev2", events(data, day(1)));
        }
        data = null;
        _step = "t";
        // Task deadlines (with my own status) and pending logistics, from the past week on.
        get("company?select=task_deadline(id,title,due_date,team,task_status(status)),logistics_task_assignment(status,logistics_task(title,task_date,time_start,due_date))" +
            "&id=eq." + _company + "&task_deadline.due_date=gte." + day(-7) + "&task_deadline.task_status.user_id=eq." + _uid +
            "&logistics_task_assignment.status=eq.pending&logistics_task_assignment.limit=30",
            method(:onTasks));
    }

    function onTasks(code as Number, data as Dictionary or String or Null) as Void {
        if (retryAuth(code)) {
            return;
        }
        if (code != 200 || !(data instanceof Dictionary)) {
            finish(netError(code));
            return;
        }
        // Deadlines not marked done, by due date: [DD.MM, title] to show, and their ids.
        var dl = [] as Array;
        var td = data["task_deadline"];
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
                var due = t["due_date"] as String;
                dl = insert(dl, [due, clean(t["title"], 48), t["id"]], 0);
            }
        }
        var dtl = [];
        var dti = [];
        for (var i = 0; i < dl.size(); i++) {
            var t = dl[i] as Array;
            var due = t[0] as String;
            dtl.add([due.substring(8, 10) + "." + due.substring(5, 7), t[1]]);
            dti.add(t[2]);
        }
        _out.put("dt", dl.size());
        _out.put("dtl", _lite ? dtl.slice(0, 3) : dtl.slice(0, 8));
        _out.put("dti", _lite ? dti.slice(0, 3) : dti.slice(0, 8));

        // Logistics, as the server sends them: [DD.MM, HH:MM, title].
        var lt = [] as Array;
        var la = data["logistics_task_assignment"];
        if (la instanceof Array) {
            for (var i = 0; i < la.size(); i++) {
                var a = la[i];
                var t = a instanceof Dictionary ? a["logistics_task"] : null;
                if (!(t instanceof Dictionary)) {
                    continue;
                }
                var d = t["task_date"] instanceof String ? t["task_date"] as String : (t["due_date"] instanceof String ? t["due_date"] as String : "9999-99-99");
                lt = insert(lt, [d, t["time_start"] instanceof String ? (t["time_start"] as String).substring(0, 5) : "", clean(t["title"], 48)], 0);
            }
        }
        var ltl = [];
        for (var i = 0; i < lt.size() && i < (_lite ? 3 : 8); i++) {
            var t = lt[i] as Array;
            var d = t[0] as String;
            ltl.add([d.equals("9999-99-99") ? "" : d.substring(8, 10) + "." + d.substring(5, 7), t[1], t[2]]);
        }
        _out.put("lt", lt.size());
        _out.put("ltl", ltl);
        data = null;
        if (_lite) {
            finish(null);
            return;
        }
        var now = isoNow();
        _step = "l";
        get("company?select=" +
            "message(title,content,target_team)," +
            "poll(title,target_team,poll_vote(id))," +
            "form(title,closes_at,target_team,form_response(id))," +
            "mashov(id,title)," +
            "inquiry(last_activity_at,last_activity_user_id,inquiry_read(last_read_at))" +
            "&id=eq." + _company +
            "&message.is_hidden=eq.false&message.or=(expires_at.is.null,expires_at.gt." + now + ")&message.order=created_at.desc&message.limit=5" +
            "&poll.is_completed=eq.false&poll.or=(expires_at.is.null,expires_at.gt." + now + ")&poll.poll_vote.voter_id=eq." + _uid +
            "&form.form_response.user_id=eq." + _uid + "&form.order=created_at.desc&form.limit=50" +
            "&mashov.is_active=eq.true&mashov.order=created_at.desc&mashov.limit=20" +
            "&inquiry.inquiry_read.user_id=eq." + _uid + "&inquiry.order=last_activity_at.desc&inquiry.limit=100",
            method(:onLists));
    }

    function onLists(code as Number, data as Dictionary or String or Null) as Void {
        if (retryAuth(code)) {
            return;
        }
        if (code != 200 || !(data instanceof Dictionary)) {
            finish(netError(code));
            return;
        }
        var msg = [];
        var ms = data["message"];
        if (ms instanceof Array) {
            for (var i = 0; i < ms.size(); i++) {
                var m = ms[i];
                if (m instanceof Dictionary && forTeam(m["target_team"])) {
                    msg.add([clean(m["title"], 60), plain(m["content"], 160)]);
                }
            }
        }
        _out.put("msg", msg);

        var pll = [];
        var ps = data["poll"];
        if (ps instanceof Array) {
            for (var i = 0; i < ps.size(); i++) {
                var p = ps[i];
                if (p instanceof Dictionary && forTeam(p["target_team"]) && count(p["poll_vote"]) == 0) {
                    pll.add(clean(p["title"], 60));
                }
            }
        }
        _out.put("pl", pll.size());
        _out.put("pll", pll.slice(0, 5));

        var fml = [];
        var fs = data["form"];
        if (fs instanceof Array) {
            var now = isoKey(isoNow());
            for (var i = 0; i < fs.size(); i++) {
                var f = fs[i];
                if (!(f instanceof Dictionary) || !forTeam(f["target_team"]) || count(f["form_response"]) > 0) {
                    continue;
                }
                if (f["closes_at"] instanceof String && isoKey(f["closes_at"] as String) <= now) {
                    continue;
                }
                fml.add(clean(f["title"], 60));
            }
        }
        _out.put("fm", fml.size());
        _out.put("fml", fml.slice(0, 5));

        // Active feedback forms: whether I finished each is asked next (my_mashov_progress).
        // Their questions are not fetched: they are large, and the watch could not read them.
        _mashov = [] as Array<Array>;
        var mb = data["mashov"];
        if (mb instanceof Array) {
            for (var i = 0; i < mb.size(); i++) {
                var m = mb[i];
                if (m instanceof Dictionary && m["id"] instanceof String) {
                    _mashov.add([m["id"], clean(m["title"], 60)]);
                }
            }
        }

        // Inquiries with activity by someone else since I last read them (the server's rule).
        var unread = 0;
        var iq = data["inquiry"];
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
        data = null;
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
        _step = "m";
        // The site's own check (a function in the database): [{mashov_id, complete}, ...].
        Communications.makeWebRequest(
            Mode.URL + "/rest/v1/rpc/my_mashov_progress",
            { "p_mashov_ids" => ids },
            {
                :method => Communications.HTTP_REQUEST_METHOD_POST,
                :headers => {
                    "apikey" => Mode.ANON,
                    "Authorization" => "Bearer " + Application.Storage.getValue("access"),
                    "Content-Type" => Communications.REQUEST_CONTENT_TYPE_JSON
                },
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
            },
            method(:onProgress)
        );
    }

    // Feedback forms I have not finished. An answer that is not a list (or a failure) leaves the
    // count out rather than failing the whole refresh.
    // The callback type is the SDK's, which names no Array; PostgREST sends this one as a list.
    function onProgress(code as Number, data as Dictionary or String or ByteArray or PersistedContent.Iterator or Null) as Void {
        var done = {} as Dictionary;
        var list = data as Object;
        if (code == 200 && list instanceof Array) {
            for (var i = 0; i < list.size(); i++) {
                var p = list[i];
                if (p instanceof Dictionary && p["complete"] == true) {
                    done.put(p["mashov_id"], true);
                }
            }
            var mbl = [];
            for (var i = 0; i < _mashov.size(); i++) {
                var m = _mashov[i];
                if (!done.hasKey(m[0])) {
                    mbl.add(m[1]);
                }
            }
            _out.put("mb", mbl.size());
            _out.put("mbl", mbl.slice(0, 5));
        } else {
            System.println("mashov progress: " + code);
        }
        _mashov = [] as Array<Array>;
        finish(null);
    }

    // ---------- the summary's pieces ----------

    // A day's events as the site shows them: my personal schedule, if I have one that day, replaces
    // the company's and team's. [start, end, title, location, category], by start, repeats dropped.
    private function events(data as Dictionary, date as String) as Array {
        var own = rowsOn(data["personal_schedule"], date);
        var rows = own.size() > 0 ? own : rowsOn(data["daily_schedule"], date);
        if (own.size() == 0) {
            rows.addAll(rowsOn(data["team_schedule"], date));
        }
        var out = [] as Array;
        for (var i = 0; i < rows.size(); i++) {
            var e = rows[i];
            if (!(e instanceof Dictionary) || e["hidden"] == true || !(e["time_start"] instanceof String)) {
                continue;
            }
            var s = (e["time_start"] as String).substring(0, 5);
            var en = e["time_end"] instanceof String ? (e["time_end"] as String).substring(0, 5) : "";
            var title = clean(e["title"], 48);
            var dup = false;
            for (var j = 0; j < out.size(); j++) {
                var o = out[j] as Array;
                if (s.equals(o[0]) && en.equals(o[1]) && title.equals(o[2])) {
                    dup = true;
                    break;
                }
            }
            if (!dup) {
                out = insert(out, [s, en, title, _lite ? "" : clean(e["location"], 32), clean(e["category"], 18)], 0);
            }
            if (out.size() >= (_lite ? 16 : 30)) {
                break;
            }
        }
        return out;
    }

    // The events of every row of `rows` dated `date`.
    private function rowsOn(rows, date as String) as Array {
        var out = [];
        if (!(rows instanceof Array)) {
            return out;
        }
        for (var i = 0; i < rows.size(); i++) {
            var r = rows[i];
            if (r instanceof Dictionary && date.equals(r["date"]) && r["events"] instanceof Array) {
                out.addAll(r["events"] as Array);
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

    private function forTeam(target) as Boolean {
        return target == null || _team == null || _team.equals(target);
    }

    private function count(v) as Number {
        return v instanceof Array ? v.size() : 0;
    }

    // ---------- helpers ----------

    // A copy of `arr` with `item` put in order of its String at `idx` ("HH:MM" or "YYYY-MM-DD").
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

    // a < b, for same-shaped digit strings.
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

    // Text without what the watch fonts can't draw (emoji, joiners), trimmed, at most `max` long.
    private function clean(v, max as Number) as String {
        if (!(v instanceof String)) {
            return "";
        }
        var c = (v as String).toCharArray();
        var out = [];
        for (var i = 0; i < c.size() && out.size() < max; i++) {
            var n = c[i].toNumber();
            if (n >= 0x2100 || n == 0x200D || (n >= 0xFE00 && n <= 0xFE0F)) {
                continue;
            }
            out.add(c[i]);
        }
        return trim(StringUtil.charArrayToString(out));
    }

    // A message's HTML as one plain line: tags dropped, a few entities decoded, links as "(קישור)".
    private function plain(v, max as Number) as String {
        if (!(v instanceof String)) {
            return "";
        }
        var c = (v as String).toCharArray();
        var out = "";
        var i = 0;
        while (i < c.size() && out.length() < max) {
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
                while (j < c.size() && j < i + 8 && c[j] != ';') {
                    ent += c[j];
                    j++;
                }
                if (j < c.size() && c[j] == ';') {
                    out += ent.equals("amp") ? "&" : ent.equals("quot") ? "\"" : ent.equals("lt") ? "<" : ent.equals("gt") ? ">" : ent.equals("nbsp") ? " " : "";
                    i = j + 1;
                    continue;
                }
            }
            if (ch == 'h' && i + 4 < c.size() && c[i + 1] == 't' && c[i + 2] == 't' && c[i + 3] == 'p') {
                while (i < c.size() && c[i] != ' ' && c[i] != '<' && c[i] != '\n') {
                    i++;
                }
                out += "(קישור)";
                continue;
            }
            if (ch == '\n' || ch == '\r' || ch == '\t') {
                out = space(out);
            } else if (!(n >= 0x2100 || n == 0x200D || (n >= 0xFE00 && n <= 0xFE0F))) {
                out += ch;
            }
            i++;
        }
        out = trim(out);
        return out.length() > max ? trim(out.substring(0, max - 1)) + "…" : out;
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
        if (code == -402 || code == -403) {
            return "יותר מדי נתונים לשעון (" + code + ").";
        }
        // Short, so the home screen shows it whole: the code and the step (p, s, t, l).
        return "שגיאה " + code + " " + _step;
    }

    private function finish(err as String?) as Void {
        if (err == null) {
            Store.save(_out);
        }
        System.println(Store.today() + " " + hhmm(Store.nowMinutes()) + " direct " + (_lite ? "lite " : "") + (err == null ? "ok" : "ERR " + err) +
            " | ev " + Store.list(_out, "ev").size() + " ev2 " + Store.list(_out, "ev2").size() + " msg " + Store.list(_out, "msg").size() + " pl " + Store.num(_out, "pl") + " fm " + Store.num(_out, "fm") + " mb " + Store.num(_out, "mb") + " inq " + Store.num(_out, "inq") + " dt " + Store.num(_out, "dt") + " lt " + Store.num(_out, "lt"));
        _out = {};
        _done.invoke(err);
    }
}
