// The app's first screen: pairing while the watch has no token, else the home screen, which
// HomeView draws: the event on now (or next), which opens the day's schedule (ScheduleView),
// what is open, and messages, which open their own screens (SectionView).
// This view also does the talking to the server: the summary, pairing and unpairing. All of it
// goes through the phone's Bluetooth, which comes and goes, so nothing waits for it: the
// screens always draw what is saved, and tick() tries again and gives up on what got stuck.
import Toybox.Application;
import Toybox.Attention;
import Toybox.Background;
import Toybox.Communications;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.PersistedContent;
import Toybox.System;
import Toybox.Time;
import Toybox.Timer;
import Toybox.WatchUi;

// Colours, fonts and icons the screens share.
module Ui {
    const ACCENT = 0x4FA3FF;
    const NOW = 0x5BD67A;
    const WARN = 0xFF8A65;

    var fs = null;       // Hebrew fonts: small, large, extra large
    var fl = null;
    var fxl = null;      // these two load when first used: xl(), digits()
    var fnum = null;
    var version = 0;     // bumped on every new summary, so the screens rebuild

    // Of the screen. Asking the system builds a large object, too slow for every draw.
    var rect = false;
    var width = 0;
    var height = 0;

    // An event's colour by its kind (ev[4], from the server's kind()).
    function kindColor(e as Array) as Number {
        var k = e.size() > 4 ? e[4] : null;
        if ("a".equals(k)) { return 0x3B82F6; }   // academy
        if ("t".equals(k)) { return 0x22C55E; }   // team
        if ("c".equals(k)) { return 0xF97316; }   // company
        if ("b".equals(k)) { return 0x71717A; }   // breaks
        if ("m".equals(k)) { return 0x9CA3AF; }   // meals and prayers
        if ("l".equals(k)) { return 0xA855F7; }   // ל"ע
        if ("r".equals(k)) { return 0x94A3B8; }   // routine
        return 0x14B8A6;
    }

    function load() as Void {
        if (fs == null) {
            fs = WatchUi.loadResource(Rez.Fonts.HebS);
            fl = WatchUi.loadResource(Rez.Fonts.HebL);
            var ds = System.getDeviceSettings();
            rect = ds.screenShape == System.SCREEN_SHAPE_RECTANGLE;
            width = ds.screenWidth;
            height = ds.screenHeight;
        }
    }

    function xl() {
        if (fxl == null) {
            fxl = WatchUi.loadResource(Rez.Fonts.HebXL);
        }
        return fxl;
    }

    function digits() {
        if (fnum == null) {
            fnum = WatchUi.loadResource(Rez.Fonts.Num);
        }
        return fnum;
    }

    // Smooth edges for circles, lines and rounded corners: off unless asked for on every draw.
    function smooth(dc as Dc) as Void {
        if (Palette.SMOOTH && dc has :setAntiAlias) {
            dc.setAntiAlias(true);
        }
    }

    // Is the summary today's? If not, nothing in it is on now, or over.
    function live() as Boolean {
        var sum = Saved.summary();
        return sum != null && Store.today().equals(sum.get("day"));
    }

    // A length of time in minutes: "דקה", "38 דק׳", "שעה", "1:25 שע׳".
    function span(n as Number) as String {
        return Store.span(n);
    }

    // 0: a clock, 1: a ticked box, 2: a speech bubble; `r` is its half size.
    function icon(dc as Dc, kind as Number, x as Number, y as Number, r as Number, color as Number) as Void {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(r / 5 + 1);
        if (kind == 0) {
            dc.drawCircle(x, y, r);
            dc.drawLine(x, y, x, y - r * 6 / 10);
            dc.drawLine(x, y, x + r * 5 / 10, y);
        } else if (kind == 1) {
            dc.drawRoundedRectangle(x - r, y - r, 2 * r, 2 * r, r / 3);
            dc.drawLine(x - r / 2, y, x - r / 8, y + r * 4 / 10);
            dc.drawLine(x - r / 8, y + r * 4 / 10, x + r * 6 / 10, y - r * 5 / 10);
        } else {
            dc.fillRoundedRectangle(x - r, y - r * 8 / 10, 2 * r, r * 3 / 2, r / 3);
            dc.fillPolygon([[x + r / 6, y + r * 6 / 10], [x + r * 6 / 10, y + r * 6 / 10], [x + r / 2, y + r]]);
            dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
            dc.setPenWidth(2);
            dc.drawLine(x - r / 2, y - r / 3, x + r / 2, y - r / 3);
            dc.drawLine(x - r / 2, y + r / 6, x + r / 4, y + r / 6);
        }
        dc.setPenWidth(1);
    }

    // A count in a filled circle.
    function badge(dc as Dc, x as Number, y as Number, r as Number, n as Number, fill as Number) as Void {
        var s = n > 99 ? "99" : n.toString();
        // The font does not shrink with the screen: on a small one (390 px) two digits are
        // wider than the circle, so the circle grows to fit them.
        var fit = (dc.getTextWidthInPixels(s, fs) + 8) / 2;
        dc.setColor(fill, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(x, y, fit > r ? fit : r);
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y, fs, s, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }
}

class MainView extends WatchUi.View {
    private const STUCK = 40;       // seconds to wait for an answer before giving up on it
    private const FRESH = 300;      // seconds between fetches while the app stays open (see fresh())

    private var _status = null;  // a problem, or "loading"
    private var _short = null;   // the same in a word or two, for the top of the home screen
    private var _pair = null;    // the server's answer to pair/start
    private var _timer = null;
    private var _busy = false;   // a request is out, since _since
    private var _since = 0;
    private var _asked = false;  // the user asked for this fetch: show it, and what comes of it
    private var _lite = false;   // the full summary was too much for the watch: ask for the small one
    private var _next = 0;       // when to fetch (or pair) again (seconds)
    private var _fails = 0;      // in a row
    private var _online = true;
    private var _minute = -1;    // the one on the screen
    private var _focus = 0;      // the part picked with the buttons
    private var _home as Home;
    private var _direct = null;  // the direct build's fetch (Direct.mc) while it runs
    private var _clock = null;
    private var _menu = null;    // the schedule, while it is open: a new summary refills it

    function initialize() {
        View.initialize();
        Ui.load();
        _home = new Home();
    }

    function onShow() as Void {
        _menu = null;
        if (_clock == null) {
            // Runs while the app is open, under the other screens as well.
            _clock = new Timer.Timer();
            _clock.start(method(:tick), 3000, true);
        }
        if (!Store.configured()) {
            _status = "צריך להגדיר כתובת שרת (ServerUrl) לפני הבנייה";
            return;
        }
        tick();     // on opening, fetches; later only if it is time to
    }

    function onHide() as Void {
        if (_pair == null) {
            stopTimer();
        }
    }

    // Every few seconds: redraws when the minute changes (not more: a redraw costs battery),
    // drops a request that got no answer, and fetches when it is time to, or once the phone is
    // back. Public for the timer.
    function tick() as Void {
        if (_pair == null) {
            Roll.tick(self);
        }
        var now = Time.now().value();
        var minute = Store.nowMinutes();
        if (minute != _minute) {
            _minute = minute;
            WatchUi.requestUpdate();
        }
        if (_busy) {
            // The direct build has its own time limits, and must not be cut in a sign-in.
            if (now - _since > STUCK && !Mode.DIRECT) {
                cancel();
                failed(Communications.NETWORK_REQUEST_TIMED_OUT);
            }
            return;
        }
        if (_short != null && !_asked && now - _since > 15 && Saved.summary() != null) {
            // A problem was shown for long enough; if the data gets old, the screen says so.
            _short = null;
            WatchUi.requestUpdate();
        }
        var online = Store.online();
        if (online && !_online && (_fails > 0 || Store.every() == Store.REFRESH)) {
            _next = 0;      // the phone is back
            _fails = 0;
        }
        _online = online;
        if (_pair != null || now < _next || !Store.configured()) {
            return;
        }
        if (Store.every() == 0 && Store.linked()) {
            // Only by hand: refresh() is the one way to fetch. With nothing saved, say so.
            if (_status == null && Saved.summary() == null) {
                _status = "לחיצה לרענון";
                WatchUi.requestUpdate();
            }
            return;
        }
        if (!online) {
            // Nothing to show at all: say why.
            if (_status == null && Saved.summary() == null) {
                failed(Communications.BLE_CONNECTION_UNAVAILABLE);
            }
            return;
        }
        if (Store.linked()) {
            fetch();
        } else {
            startPairing();
        }
    }

    // The background saved a summary: as after a fetch, the open screens change only if it has
    // news, so that a message being read stays open.
    function reload() as Void {
        var was = Store._sum;
        Store.drop();
        if (was == null || !same(Saved.summary(), was)) {
            changed();
        } else {
            WatchUi.requestUpdate();
        }
    }

    // A new summary: every open screen is out of date.
    function changed() as Void {
        Ui.version++;
        if (_menu != null) {
            (_menu as ScheduleMenu).fill();
        }
        WatchUi.requestUpdate();
    }

    // ---------- network ----------

    // The user asks for new data, or to try pairing again.
    function refresh() as Void {
        if (!Store.configured() || (_busy && _asked)) {
            return;
        }
        _asked = true;
        if (_busy) {
            WatchUi.requestUpdate();    // one is on its way already: now it shows
            return;
        }
        if (!Store.online()) {
            _since = Time.now().value();
            failed(Communications.BLE_CONNECTION_UNAVAILABLE);
        } else if (Store.linked()) {
            fetch();
        } else {
            startPairing();
        }
    }

    // Gives up on every request that is out. Also for the roll call, whose requests are its own.
    function cancel() as Void {
        Communications.cancelAllRequests();
        _busy = false;
    }

    private function wait() as Void {
        _busy = true;
        _since = Time.now().value();
    }

    private function fetch() as Void {
        wait();
        if (Saved.summary() == null) {
            _status = "טוען…";
        }
        if (_asked || Saved.summary() == null) {
            WatchUi.requestUpdate();
        }
        if (Mode.DIRECT) {
            _direct = new Direct(false, method(:onDirect));
            (_direct as Direct).start();
            return;
        }
        Communications.makeWebRequest(
            Store.server() + "/watch/summary",
            _lite ? { "lite" => "1", "next" => "1" } : null,
            {
                :method => Communications.HTTP_REQUEST_METHOD_GET,
                :headers => { "Authorization" => "Bearer " + Store.token() },
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
            },
            method(:onSummary)
        );
    }

    function onSummary(code as Number, data as Dictionary or String or ByteArray or PersistedContent.Iterator or Null) as Void {
        if (code == Communications.REQUEST_CANCELLED || !Store.linked()) {
            return;     // given up on, or the watch was disconnected meanwhile
        }
        _busy = false;
        if (code == 200 && data instanceof Dictionary) {
            // Rebuilds the open screens only if there is news, so a message being read stays
            // open and the schedule stays where it was.
            var news = !same(data, Saved.summary());
            if (Saved.keep(data, _lite, news)) {
                Alerts.scheduleNext();
            }
            succeeded(news);
        } else if (code == 401) {
            _asked = false;
            Store.setToken(null);
            changed();
            startPairing();
        } else if (!_lite && (code == Communications.NETWORK_RESPONSE_TOO_LARGE || code == Communications.NETWORK_RESPONSE_OUT_OF_MEMORY)) {
            _lite = true;
            fetch();
        } else {
            failed(code);
        }
    }

    // The direct build's fetch is done: Direct saved the summary itself.
    function onDirect(err as String?) as Void {
        _busy = false;
        _direct = null;
        if (err == null) {
            Alerts.scheduleNext();
            succeeded(true);
        } else {
            failed(err);
        }
    }

    private function succeeded(news as Boolean) as Void {
        var shown = _asked || _status != null || _short != null;
        _status = null;
        _short = null;
        _asked = false;
        _fails = 0;
        _next = Time.now().value() + fresh();
        if (news) {
            changed();
        } else if (shown) {
            WatchUi.requestUpdate();
        }
    }

    // Seconds to the next fetch while the app stays open: 5 minutes, or longer if so set.
    private function fresh() as Number {
        var every = Store.every();
        return every > Store.REFRESH ? every * 60 : FRESH;
    }

    // Tries again in 15 seconds, then 30, 60 and so on up to 5 minutes. A fetch the user did not
    // ask for fails quietly, if there is something to show.
    private function failed(code as Number or String) as Void {
        var wait = _fails > 4 ? FRESH : 15 << _fails;
        _fails++;
        _next = Time.now().value() + (wait > FRESH ? FRESH : wait);
        if (_asked || Saved.summary() == null) {
            _status = code instanceof String ? code : errorText(code);
            _short = code == Communications.BLE_CONNECTION_UNAVAILABLE ? "אין טלפון"
                : (code == Communications.NETWORK_REQUEST_TIMED_OUT || code == Communications.BLE_HOST_TIMEOUT ? "אין תשובה"
                : (code instanceof String ? "שגיאה" : "שגיאה " + code));
        }
        _asked = false;
        WatchUi.requestUpdate();
    }

    // Do two summaries (or parts of them) say the same? All but when they were made.
    private function same(a, b) as Boolean {
        if (a instanceof Dictionary) {
            if (!(b instanceof Dictionary)) {
                return false;
            }
            var keys = a.keys();
            for (var i = 0; i < keys.size(); i++) {
                if (!"upd".equals(keys[i]) && !same(a.get(keys[i]), b.get(keys[i]))) {
                    return false;
                }
            }
            return true;
        }
        if (a instanceof Array) {
            if (!(b instanceof Array) || a.size() != b.size()) {
                return false;
            }
            for (var i = 0; i < a.size(); i++) {
                if (!same(a[i], b[i])) {
                    return false;
                }
            }
            return true;
        }
        return a == null ? b == null : (b != null && a.equals(b));
    }

    function startPairing() as Void {
        stopTimer();
        _pair = null;
        Roll.unsure();      // it may be paired with another account now
        _status = "מתחבר לשרת…";
        wait();
        WatchUi.requestUpdate();
        Communications.makeWebRequest(
            Store.server() + "/watch/pair/start",
            {},
            {
                :method => Communications.HTTP_REQUEST_METHOD_POST,
                :headers => { "Content-Type" => Communications.REQUEST_CONTENT_TYPE_JSON },
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
            },
            method(:onPairStart)
        );
    }

    function onPairStart(code as Number, data as Dictionary or String or ByteArray or PersistedContent.Iterator or Null) as Void {
        if (code == Communications.REQUEST_CANCELLED) {
            return;
        }
        _busy = false;
        _asked = false;
        if (code == 200 && data instanceof Dictionary) {
            _pair = data;
            _status = null;
            _short = null;
            _fails = 0;
            _timer = new Timer.Timer();
            _timer.start(method(:poll), 5000, true);
            sendLink();
        } else {
            failed(code);   // tick() tries again
        }
        WatchUi.requestUpdate();
    }

    function poll() as Void {
        if (_pair == null || _busy || !Store.online()) {
            return;
        }
        wait();
        Communications.makeWebRequest(
            Store.server() + "/watch/pair/poll",
            { "device_code" => _pair.get("device_code") },
            {
                :method => Communications.HTTP_REQUEST_METHOD_POST,
                :headers => { "Content-Type" => Communications.REQUEST_CONTENT_TYPE_JSON },
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
            },
            method(:onPoll)
        );
    }

    function onPoll(code as Number, data as Dictionary or String or ByteArray or PersistedContent.Iterator or Null) as Void {
        if (code == Communications.REQUEST_CANCELLED || _pair == null) {
            return;
        }
        _busy = false;
        if (code == 200 && data instanceof Dictionary && data.get("token") instanceof String) {
            stopTimer();
            _pair = null;
            Store.setToken(data.get("token") as String);
            Alerts.scheduleNext();
            if (Attention has :vibrate) {
                Attention.vibrate([new Attention.VibeProfile(60, 250)]);
            }
            refresh();
        } else if (code == 404) {
            startPairing(); // the code expired: show a new one
        }
        // 202: not linked yet. Anything else: try again on the next tick.
    }

    // Opens the pairing page on the phone, with the code filled in (through Garmin Connect,
    // which shows a notification there). A browser already signed in pairs in one tap.
    function sendLink() as Void {
        var code = _pair != null ? _pair.get("user_code") : null;
        if (code instanceof String) {
            Communications.openWebPage(Store.server() + "/w", { "pair" => code }, null);
        }
    }

    function unpair() as Void {
        var t = Store.token();
        Communications.cancelAllRequests();     // an answer to the old pairing must not be saved
        _busy = false;
        if (t != null && Store.configured()) {
            Communications.makeWebRequest(
                Store.server() + "/watch/unpair",
                {},
                {
                    :method => Communications.HTTP_REQUEST_METHOD_POST,
                    :headers => { "Authorization" => "Bearer " + t, "Content-Type" => Communications.REQUEST_CONTENT_TYPE_JSON },
                    :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
                },
                method(:onUnpaired)
            );
        }
        Store.setToken(null);
        Roll.forget();
        Background.deleteTemporalEvent();
        _focus = 0;
        startPairing();
    }

    function onUnpaired(code as Number, data as Dictionary or String or ByteArray or PersistedContent.Iterator or Null) as Void {
    }

    private function stopTimer() as Void {
        if (_timer != null) {
            _timer.stop();
            _timer = null;
        }
    }

    private function errorText(code) as String {
        if (code == Communications.BLE_CONNECTION_UNAVAILABLE) {
            return "אין חיבור לטלפון. בדקו שאפליקציית Garmin Connect פתוחה ושה-Bluetooth פעיל.";
        }
        if (code == Communications.NETWORK_REQUEST_TIMED_OUT || code == Communications.BLE_HOST_TIMEOUT) {
            return "השרת לא ענה בזמן. נסו שוב.";
        }
        if (code instanceof Number && code >= 500) {
            return "הקקסיה לא זמינה כרגע (" + code + ").";
        }
        return "שגיאת תקשורת (" + code + ").";
    }

    // ---------- input ----------

    function ready() as Boolean {
        return _pair == null && Saved.summary() != null;
    }

    function move(dir as Number) as Void {
        if (!ready()) {
            return;
        }
        _focus = (_focus + dir + 3) % 3;
        WatchUi.requestUpdate();
    }

    function open(i as Number) as Void {
        if (_pair != null) {
            sendLink(); // on the pairing screen, a tap sends the link again
            return;
        }
        if (!ready()) {
            refresh();  // nothing to show: try again
            return;
        }
        if (i < 0 || i > 2) {
            return;
        }
        _focus = i;
        if (i == 0) {
            var m = new ScheduleMenu();
            _menu = m;
            WatchUi.pushView(m, new ScheduleDelegate(self), WatchUi.SLIDE_LEFT);
            return;
        }
        var v = new SectionView(i, null);
        WatchUi.pushView(v, new SectionDelegate(v, self, 1), WatchUi.SLIDE_LEFT);
    }

    function openFocused() as Void {
        open(_pair != null ? 0 : _focus);
    }

    // The part of the home screen at a tap, or -1.
    function partAt(at as Array<Number>) as Number {
        return _home.at(at[0], at[1]);
    }

    // ---------- drawing ----------

    function onUpdate(dc as Dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        Ui.smooth(dc);
        if (_pair != null) {
            drawPairing(dc);
        } else {
            drawHome(dc);
        }
    }

    private function drawHome(dc as Dc) as Void {
        var w = dc.getWidth();
        var k = dc.getHeight();          // laid out for 454 px, scaled to the screen
        var cx = w / 2;
        var cy = k / 2;
        var c = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;
        var sum = Saved.summary();

        if (sum == null) {
            _home.clear();
            // Nothing to show yet: the problem (or "loading") in the middle, in full.
            dc.setColor(Ui.ACCENT, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, k * 70 / 454, Ui.fl, Rtl.line("קקסיה"), c);
            if (_status != null) {
                var lines = Rtl.wrap(dc, _status, Ui.fs, k * 300 / 454);
                var y = cy - lines.size() * 19 + 19;
                dc.setColor((_status.equals("טוען…") || _status.equals("מתחבר לשרת…")) ? Graphics.COLOR_LT_GRAY : Ui.WARN, Graphics.COLOR_TRANSPARENT);
                for (var i = 0; i < lines.size(); i++) {
                    dc.drawText(cx, y + i * 38, Ui.fs, lines[i], c);
                }
            }
            return;
        }

        // In the clock's place: that it is refreshing, a problem, or that the data is old.
        var note = null;
        if (_busy && _asked) {
            note = Home.REFRESHING;
        } else if (_short != null) {
            note = _short;
        } else if (Store.old(sum)) {
            note = "עודכן " + sum.get("upd");
        }
        _home.draw(dc, sum, note, _focus);
    }

    private function drawPairing(dc as Dc) as Void {
        var cx = dc.getWidth() / 2;
        var k = dc.getHeight();          // laid out for 454 px, scaled to the screen
        var c = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;
        dc.setColor(Ui.ACCENT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, k * 80 / 454, Ui.fl, Rtl.fit(dc, "חיבור לקקסיה", Ui.fl, k * 300 / 454), c);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, k * 134 / 454, Ui.fs, Rtl.fit(dc, "נשלח קישור לטלפון.", Ui.fs, k * 340 / 454), c);
        dc.drawText(cx, k * 170 / 454, Ui.fs, Rtl.fit(dc, "פותחים אותו ומאשרים.", Ui.fs, k * 380 / 454), c);
        // The code on a dark card: the page shows it too, to check it is this watch.
        var code = _pair.get("user_code") instanceof String ? _pair.get("user_code") as String : "";
        var cw = dc.getTextWidthInPixels(code, Ui.xl()) + k * 40 / 454;
        dc.setColor(Palette.CARD_FOCUS, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(cx - cw / 2, k * 205 / 454, cw, k * 66 / 454, k * 16 / 454);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, k * 238 / 454, Ui.xl(), code, c);
        // If the link does not arrive: the address, to type in the phone's browser.
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, k * 302 / 454, Ui.fs, Rtl.fit(dc, "לא הגיע? בדפדפן בטלפון:", Ui.fs, k * 400 / 454), c);
        var url = _pair.get("url") instanceof String ? _pair.get("url") as String : "";
        var y = k * 336 / 454;
        if (dc.getTextWidthInPixels(url, Ui.fs) > k * 380 / 454 && url.find(".") != null) {
            // Too wide: break after the first dot.
            var dot = url.find(".") as Number;
            dc.drawText(cx, y, Ui.fs, url.substring(0, dot + 1), c);
            y += k * 32 / 454;
            dc.drawText(cx, y, Ui.fs, url.substring(dot + 1, url.length()), c);
        } else {
            dc.drawText(cx, y, Ui.fs, url, c);
        }
        dc.setColor(Ui.ACCENT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, y + k * 40 / 454, Ui.fs, Rtl.fit(dc, "לחיצה: שליחה שוב", Ui.fs, k * 280 / 454), c);
    }
}

class MainDelegate extends WatchUi.BehaviorDelegate {
    private var _view as MainView;

    function initialize(view as MainView) {
        BehaviorDelegate.initialize();
        _view = view;
    }

    function onNextPage() as Boolean {
        _view.move(1);
        return true;
    }

    function onPreviousPage() as Boolean {
        _view.move(-1);
        return true;
    }

    // Not handled here, so that a tap comes to onTap and START to onKey.
    function onSelect() as Boolean {
        return false;
    }

    function onTap(evt as WatchUi.ClickEvent) as Boolean {
        _view.open(_view.partAt(evt.getCoordinates()));
        return true;
    }

    function onKey(evt as WatchUi.KeyEvent) as Boolean {
        if (evt.getKey() == WatchUi.KEY_ENTER) {
            _view.openFocused();
            return true;
        }
        return false;
    }

    function onMenu() as Boolean {
        HebMenu.settings(_view, 0);
        return true;
    }
}

// Menus drawn in the app's own Hebrew font (the system font has no Hebrew).
module HebMenu {
    function make(title as String, items as Array) as WatchUi.CustomMenu {
        var menu = new WatchUi.CustomMenu(84, Graphics.COLOR_BLACK, { :title => new MenuTitle(Ui.fl, title) });
        for (var i = 0; i < items.size(); i++) {
            var it = items[i] as Array;
            menu.addItem(new HebItem(it[0], it[1] as String, it[2], Ui.fl));
        }
        return menu;
    }

    // The home screen's styles, the one in use marked.
    function styles(view as MainView) as Void {
        var names = Home.names();
        var items = [];
        for (var i = 0; i < names.size(); i++) {
            var it = i == Home.style();
            items.add([i, it ? "• " + names[i] : names[i], it ? Ui.NOW : null]);
        }
        var menu = make("עיצוב", items);
        menu.setFocus(Home.style());
        WatchUi.switchToView(menu, new KakasMenuDelegate(view, 0), WatchUi.SLIDE_LEFT);
    }

    // The settings, each showing its value; selecting one changes it.
    function prefs(focus as Number) as WatchUi.CustomMenu {
        var lead = Store.alertLead();
        var every = Store.every();
        var menu = make("הגדרות", [
            [:alert, lead == 0 ? "התראה: כבויה" : "התראה: " + lead + " דק׳", null],
            [:skip, Store.skipOn() ? "הפסקות: מדלג" : "הפסקות: מציג", null],
            [:brief, Store.briefOn() ? "תדריך: פועל" : "תדריך: כבוי", null],
            [:prayers, Store.prayersHidden() ? "תפילות: מוסתרות" : "תפילות: מוצגות", null],
            [:every, "רענון: " + (every == 0 ? "ידני" : (every == 180 ? "3 שעות" : Store.span(every))), null]
        ]);
        menu.setFocus(focus);
        return menu;
    }

    // From the home screen (depth 0) or a section (depth 1).
    function settings(view as MainView, depth as Number) as Void {
        var items = Roll.offered() ? [[:roll, "ממ\"יה", null]] : [];
        items.addAll([[:refresh, "רענון", null], [:style, "עיצוב המסך", null],
            [:timeline, "ציר זמן", null], [:prefs, "הגדרות", null]]);
        if (!Mode.DIRECT) {     // the direct build has no pairing to undo: its login is built in
            items.add([:unpair, "ניתוק השעון", Ui.WARN]);
        }
        WatchUi.pushView(make("קקסיה", items),
            new KakasMenuDelegate(view, depth), WatchUi.SLIDE_UP);
    }
}

class MenuTitle extends WatchUi.Drawable {
    private var _font;
    private var _text as String;
    private var _line = null;

    function initialize(font, text as String) {
        Drawable.initialize({});
        _font = font;
        _text = text;
    }

    function draw(dc as Dc) as Void {
        dc.setColor(Ui.ACCENT, Graphics.COLOR_TRANSPARENT);
        var w = dc.getWidth();
        if (_line == null) {
            _line = Rtl.fit(dc, _text, _font, w * 2 / 3);
        }
        dc.drawText(w / 2, dc.getHeight() * 2 / 3, _font, _line as String,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }
}

class HebItem extends WatchUi.CustomMenuItem {
    private var _text as String;
    private var _color;
    private var _font;
    private var _line = null;       // ready to draw: a scroll draws it again on every step

    function initialize(id, text as String, color, font) {
        CustomMenuItem.initialize(id, {});
        _text = text;
        _color = color;
        _font = font;
    }

    function draw(dc as Dc) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        // The menu marks the focused item itself.
        dc.setColor(_color != null ? _color as Number : Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        if (_line == null) {
            _line = Rtl.fit(dc, _text, _font, w * 5 / 6);
        }
        dc.drawText(w / 2, h / 2, _font, _line as String,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }
}

class KakasMenuDelegate extends WatchUi.Menu2InputDelegate {
    private var _view as MainView;
    private var _depth as Number;    // screens under the menu to close as well on disconnect

    function initialize(view as MainView, depth as Number) {
        Menu2InputDelegate.initialize();
        _view = view;
        _depth = depth;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :roll) {
            WatchUi.switchToView(RollMenus.open(), new RollDelegate(false), WatchUi.SLIDE_LEFT);
        } else if (id == :refresh) {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            _view.refresh();
        } else if (id == :style) {
            HebMenu.styles(_view);
        } else if (id instanceof Number) {
            Home.setStyle(id);
            WatchUi.popView(WatchUi.SLIDE_DOWN);
        } else if (id == :timeline) {
            var t = new TimelineView(true);
            WatchUi.switchToView(t, new TimelineDelegate(t, _view, _depth + 1), WatchUi.SLIDE_LEFT);
        } else if (id == :prefs) {
            WatchUi.switchToView(HebMenu.prefs(0), new KakasMenuDelegate(_view, _depth), WatchUi.SLIDE_LEFT);
        } else if (id == :alert || id == :skip || id == :brief || id == :prayers || id == :every) {
            // Change it, then show the menu again with the new value.
            var s = Application.Storage;
            var focus = 0;
            if (id == :alert) {
                var l = Store.alertLead();
                s.setValue("sAlert", l == 0 ? 5 : (l == 5 ? 10 : (l == 10 ? 15 : 0)));
            } else if (id == :skip) {
                s.setValue("sSkip", !Store.skipOn());
                focus = 1;
            } else if (id == :brief) {
                s.setValue("sBrief", !Store.briefOn());
                focus = 2;
            } else if (id == :every) {
                var e = Store.every();
                s.setValue("sEvery", e == 15 ? 30 : (e == 30 ? 60 : (e == 60 ? 180 : (e == 180 ? 0 : 15))));
                focus = 4;
            } else {
                Saved.hidePrayers(!Store.prayersHidden());
                focus = 3;
            }
            Alerts.scheduleNext();
            _view.changed();
            WatchUi.switchToView(HebMenu.prefs(focus), new KakasMenuDelegate(_view, _depth), WatchUi.SLIDE_IMMEDIATE);
        } else if (id == :unpair) {
            // Asked first, with "cancel" on top.
            WatchUi.switchToView(
                HebMenu.make("לנתק את השעון?", [[:cancel, "ביטול", null], [:yes, "ניתוק", Ui.WARN]]),
                new KakasMenuDelegate(_view, _depth), WatchUi.SLIDE_LEFT);
        } else if (id == :yes) {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            for (var i = 0; i < _depth; i++) {
                WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
            }
            _view.unpair();
        } else {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
        }
    }
}
