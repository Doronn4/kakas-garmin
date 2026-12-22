// The app's first screen: pairing while the watch has no token, else the home screen:
// three tiles (today, what is open, messages), each opening its own screen (SectionView).
// This view also does the talking to the server: the summary, pairing and unpairing.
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
    var fxl = null;
    var version = 0;     // bumped on every new summary, so the screens rebuild
    var _sum = null;     // the summary as last read, and Store.stamp then
    var _stamp = -1;
    var _fits = {};      // fit()'s results

    // Store.summary(), read from storage only when it has changed: it is up to three stored
    // parts to load and merge, too slow to do on every draw. Not to be changed by the caller.
    function summary() as Dictionary? {
        if (_stamp != Store.stamp) {
            _sum = Store.summary();
            _stamp = Store.stamp;
        }
        return _sum as Dictionary?;
    }

    // Rtl.fit(), remembered: it goes over the text letter by letter, and the screens draw the
    // same few lines again and again.
    function fit(dc as Dc, s as String, font, width as Number) as String {
        var key = (font == fl ? "l" : "s") + width + s;
        var r = _fits.get(key);
        if (r == null) {
            if (_fits.size() >= 40) {
                _fits = {};
            }
            r = Rtl.fit(dc, s, font, width);
            _fits.put(key, r);
        }
        return r as String;
    }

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
            fxl = WatchUi.loadResource(Rez.Fonts.HebXL);
        }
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
    protected var _status = null;  // an error, or "loading", instead of / above the data
    protected var _pair = null;    // the server's answer to pair/start
    private var _timer = null;
    protected var _busy = false;
    private var _last = 0;       // when the summary was last asked for (seconds)
    private var _focus = 0;      // the tile picked with the buttons
    private var _tiles = [];     // [top, bottom] of each tile, for taps
    private var _direct = null;  // the direct build's fetch (Direct.mc) while it runs

    function initialize() {
        View.initialize();
    }

    function onShow() as Void {
        if (!Store.configured()) {
            _status = "צריך להגדיר כתובת שרת (ServerUrl) לפני הבנייה";
        } else if (!Store.linked()) {
            if (_pair == null) {
                startPairing();
            }
        } else if (Time.now().value() - _last > 60) {
            // On opening, and on coming back from a screen at most once a minute.
            refresh();
        }
    }

    function onHide() as Void {
        if (_pair == null) {
            stopTimer();
        }
    }

    // ---------- network ----------

    function refresh() as Void {
        var t = Store.token();
        if (!Store.configured() || _busy) {
            return;
        }
        if (!Store.linked()) {
            startPairing();
            return;
        }
        _busy = true;
        _last = Time.now().value();
        if (Ui.summary() == null) {
            _status = "טוען…";
        }
        WatchUi.requestUpdate();
        if (Mode.DIRECT) {
            _direct = new Direct(false, method(:onDirect));
            (_direct as Direct).start();
            return;
        }
        Communications.makeWebRequest(
            Store.server() + "/watch/summary",
            null,
            {
                :method => Communications.HTTP_REQUEST_METHOD_GET,
                :headers => { "Authorization" => "Bearer " + t },
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
            },
            method(:onSummary)
        );
    }

    function onSummary(code as Number, data as Dictionary or String or ByteArray or PersistedContent.Iterator or Null) as Void {
        _busy = false;
        if (code == 200 && data instanceof Dictionary) {
            Store.save(data, false);
            Alerts.scheduleNext();
            _status = null;
        } else if (code == 401) {
            Store.setToken(null);
            startPairing();
            return;
        } else {
            _status = errorText(code);
        }
        Ui.version++;
        WatchUi.requestUpdate();
    }

    // The direct build's fetch is done: Direct saved the summary itself.
    function onDirect(err as String?) as Void {
        _busy = false;
        _direct = null;
        _status = err;
        Alerts.scheduleNext();
        Ui.version++;
        WatchUi.requestUpdate();
    }

    function busy() as Boolean {
        return _busy;
    }

    function startPairing() as Void {
        stopTimer();
        _pair = null;
        _status = "מתחבר לשרת…";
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
        if (code == 200 && data instanceof Dictionary) {
            _pair = data;
            _status = null;
            _timer = new Timer.Timer();
            _timer.start(method(:poll), 5000, true);
            sendLink();
        } else {
            _status = errorText(code);
        }
        WatchUi.requestUpdate();
    }

    function poll() as Void {
        if (_pair == null || _busy) {
            return;
        }
        _busy = true;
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
        if (code == Communications.NETWORK_REQUEST_TIMED_OUT) {
            return "השרת לא ענה בזמן. נסו שוב.";
        }
        if (code instanceof Number && code >= 500) {
            return "הקקסיה לא זמינה כרגע (" + code + ").";
        }
        return "שגיאת תקשורת (" + code + ").";
    }

    // ---------- input ----------

    function ready() as Boolean {
        return _pair == null && Ui.summary() != null;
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
        if (!ready() || i < 0 || i > 2) {
            return;
        }
        _focus = i;
        var v = new SectionView(i);
        WatchUi.pushView(v, new SectionDelegate(v, self), WatchUi.SLIDE_LEFT);
    }

    function openFocused() as Void {
        open(_pair != null ? 0 : _focus);
    }

    // The tile at `y`, or -1.
    function tileAt(y as Number) as Number {
        for (var i = 0; i < _tiles.size(); i++) {
            var t = (_tiles as Array)[i] as Array;
            if (y >= (t[0] as Number) && y < (t[1] as Number)) {
                return i;
            }
        }
        return -1;
    }

    // ---------- drawing ----------

    function onUpdate(dc as Dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        if (_pair != null) {
            drawPairing(dc);
        } else {
            drawHome(dc);
        }
    }

    protected function drawHome(dc as Dc) as Void {
        Ui.load();
        var w = dc.getWidth();
        var k = dc.getHeight();          // laid out for 454 px, scaled to the screen
        var cx = w / 2;
        var cy = k / 2;
        var c = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;
        var sum = Ui.summary();
        _tiles = [];

        ring(dc, sum);
        if (sum != null) {
            dots(dc);
        }
        dc.setColor(Ui.ACCENT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, k * 50 / 454, Ui.fl, Rtl.line("קקסיה"), c);

        // Under the name: refreshing, when it was updated (orange if long ago), or a problem.
        var st = null;
        var color = Graphics.COLOR_LT_GRAY;
        if (_busy) {
            st = "מרענן…";
        } else if (_status != null && sum != null) {
            st = _status;
            color = Ui.WARN;
        } else if (sum != null && sum.get("upd") instanceof String) {
            st = (Store.old(sum) ? "לא עודכן מאז " : "עודכן ") + sum.get("upd");
            color = Store.old(sum) ? Ui.WARN : Graphics.COLOR_LT_GRAY;
        }
        if (st != null) {
            dc.setColor(color, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, k * 89 / 454, Ui.fs, Ui.fit(dc, st, Ui.fs, k * 260 / 454), c);
        }
        if (sum == null) {
            // Nothing to show yet: the problem (or "loading") in the middle, in full.
            if (_status != null) {
                var lines = Rtl.wrap(dc, _status, Ui.fs, k * 300 / 454);
                var y = cy - lines.size() * 19 + 19;
                dc.setColor(_status.equals("טוען…") ? Graphics.COLOR_LT_GRAY : Ui.WARN, Graphics.COLOR_TRANSPARENT);
                for (var i = 0; i < lines.size(); i++) {
                    dc.drawText(cx, y + i * 38, Ui.fs, lines[i], c);
                }
            }
            return;
        }

        var stale = !Store.today().equals(sum.get("day"));
        var now = Store.nowMinutes();
        var ev = Store.list(sum, "ev");
        var left = 0;
        if (!stale) {
            for (var i = 0; i < ev.size(); i++) {
                if (!Store.isOver(ev[i] as Array, now)) {
                    left++;
                }
            }
        }
        var next = Store.nextLine(sum);
        var open = Store.num(sum, "inq") + Store.num(sum, "lt") + Store.num(sum, "dt") + Store.num(sum, "mb") + Store.num(sum, "pl") + Store.num(sum, "fm");
        var msgs = Store.list(sum, "msg");
        var msg = "אין הודעות";
        if (msgs.size() > 0) {
            var m = msgs[0] as Array;
            msg = m[0] instanceof String && (m[0] as String).length() > 0 ? m[0] as String : m[1] as String;
        }
        var tiles = [
            ["היום", next, next.find("עכשיו") == 0 ? Ui.NOW : Graphics.COLOR_LT_GRAY, left, 0],
            ["לטיפול", Store.counts(sum), Graphics.COLOR_LT_GRAY, open, 1],
            ["הודעות", msg, Graphics.COLOR_LT_GRAY, msgs.size(), 2]
        ];

        // Three tiles, each as wide as the round screen allows at its far edge. A rectangle
        // (the Venu Sq 2) has no edge to keep clear of.
        var th = k * 80 / 454;
        var gap = k * 9 / 454;
        var top = k * 116 / 454;
        var rad = cx;
        var round = System.getDeviceSettings().screenShape != System.SCREEN_SHAPE_RECTANGLE;
        for (var i = 0; i < 3; i++) {
            var t = tiles[i] as Array;
            var y0 = top + i * (th + gap);
            var y1 = y0 + th;
            var d = !round ? 0 : (y0 - cy).abs() > (y1 - cy).abs() ? (y0 - cy).abs() : (y1 - cy).abs();
            var half = Math.sqrt(rad * rad - d * d).toNumber() - k * 14 / 454;
            if (half > k * 178 / 454) {
                half = k * 178 / 454;
            }
            var x0 = cx - half;
            var x1 = cx + half;
            _tiles.add([y0, y1]);
            var focused = i == _focus;
            dc.setColor(focused ? Palette.CARD_FOCUS : Palette.CARD, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(x0, y0, x1 - x0, th, th / 4);
            if (focused) {
                dc.setColor(Ui.ACCENT, Graphics.COLOR_TRANSPARENT);
                dc.setPenWidth(3);
                dc.drawRoundedRectangle(x0, y0, x1 - x0, th, th / 4);
                dc.setPenWidth(1);
            }
            // The icon at the right (where Hebrew starts), the count at the left.
            var ix = x1 - th / 2;
            var iy = y0 + th / 2;
            Ui.icon(dc, t[4] as Number, ix, iy, th * 22 / 100, Ui.ACCENT);
            var n = t[3] as Number;
            var textLeft = x0 + th / 4;
            if (n > 0) {
                Ui.badge(dc, x0 + th / 2, iy, th * 24 / 100, n, t[4] == 0 ? Ui.NOW : Ui.ACCENT);
                textLeft = x0 + th;
            }
            var tr = ix - th / 2 + th / 10;
            var tw = tr - textLeft;
            dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
            dc.drawText(tr, y0 + th * 32 / 100, Ui.fl, Ui.fit(dc, t[0] as String, Ui.fl, tw), Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER);
            dc.setColor(t[2] as Number, Graphics.COLOR_TRANSPARENT);
            dc.drawText(tr, y0 + th * 74 / 100, Ui.fs, Ui.fit(dc, t[1] as String, Ui.fs, tw), Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER);
        }
    }

    // Under the tiles, on a touchscreen: three dots that open the menu, which is otherwise only
    // on a held button.
    private function dots(dc as Dc) as Void {
        if (!System.getDeviceSettings().isTouchScreen) {
            return;
        }
        var k = dc.getHeight();
        var r = k * 5 / 454;
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        for (var i = -1; i <= 1; i++) {
            dc.fillCircle(dc.getWidth() / 2 + i * r * 4, k * 408 / 454, r);
        }
    }

    // Whether a tap at `y` is on the dots.
    function onDots(y as Number) as Boolean {
        return ready() && _tiles.size() == 3 && y >= (((_tiles as Array)[2] as Array)[1] as Number);
    }

    // Along the screen's edge: how far into the event now we are, in its kind's colour.
    protected function ring(dc as Dc, sum) as Void {
        if (sum == null || !Store.today().equals(sum.get("day"))) {
            return;
        }
        var now = Store.nowMinutes();
        var ev = Store.list(sum, "ev");
        var cur = null;
        for (var i = 0; i < ev.size() && cur == null; i++) {
            var e = ev[i] as Array;
            var s = Store.minutes(e[0]);
            var en = Store.minutes(e[1]);
            if (s >= 0 && s <= now && now < en && !(Store.skipOn() && Store.filler(e))) {
                cur = e;
            }
        }
        if (cur == null) {
            return;
        }
        var s = Store.minutes(cur[0]);
        var p = (now - s).toFloat() / (Store.minutes(cur[1]) - s);
        var w = dc.getWidth();
        var r = w / 2 - 5;
        dc.setPenWidth(6);
        dc.setColor(0x1F1F1F, Graphics.COLOR_TRANSPARENT);
        dc.drawCircle(w / 2, dc.getHeight() / 2, r);
        if (p > 0.01) {
            var end = 90 - (360 * (p > 1.0 ? 1.0 : p)).toNumber();
            dc.setColor(Ui.kindColor(cur), Graphics.COLOR_TRANSPARENT);
            dc.drawArc(w / 2, dc.getHeight() / 2, r, Graphics.ARC_CLOCKWISE, 90, end == 90 ? 89 : end);
        }
        dc.setPenWidth(1);
    }

    private function drawPairing(dc as Dc) as Void {
        Ui.load();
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
        var cw = dc.getTextWidthInPixels(code, Ui.fxl) + k * 40 / 454;
        dc.setColor(Palette.CARD_FOCUS, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(cx - cw / 2, k * 205 / 454, cw, k * 66 / 454, k * 16 / 454);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, k * 238 / 454, Ui.fxl, code, c);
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
        var y = evt.getCoordinates()[1];
        if (_view.onDots(y)) {
            return onMenu();
        }
        _view.open(_view.tileAt(y));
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

    // The settings, each showing its value; selecting one changes it.
    function prefs(focus as Number) as WatchUi.CustomMenu {
        var lead = Store.alertLead();
        var menu = make("הגדרות", [
            [:alert, lead == 0 ? "התראה: כבויה" : "התראה: " + lead + " דק׳", null],
            [:skip, Store.skipOn() ? "הפסקות: מדלג" : "הפסקות: מציג", null],
            [:brief, Store.briefOn() ? "תדריך: פועל" : "תדריך: כבוי", null]
        ]);
        menu.setFocus(focus);
        return menu;
    }

    // Refresh and disconnect, from the home screen (depth 0) or a section (depth 1).
    function settings(view as MainView, depth as Number) as Void {
        WatchUi.pushView(
            // The direct build has no pairing to undo: its login is built in.
            make("קקסיה", Mode.DIRECT
                ? [[:refresh, "רענון", null], [:timeline, "ציר זמן", null], [:prefs, "הגדרות", null]]
                : [[:refresh, "רענון", null], [:timeline, "ציר זמן", null], [:prefs, "הגדרות", null], [:unpair, "ניתוק השעון", Ui.WARN]]),
            new KakasMenuDelegate(view, depth), WatchUi.SLIDE_UP);
    }
}

class MenuTitle extends WatchUi.Drawable {
    private var _font;
    private var _text as String;

    function initialize(font, text as String) {
        Drawable.initialize({});
        _font = font;
        _text = text;
    }

    function draw(dc as Dc) as Void {
        dc.setColor(Ui.ACCENT, Graphics.COLOR_TRANSPARENT);
        var w = dc.getWidth();
        dc.drawText(w / 2, dc.getHeight() * 2 / 3, _font, Ui.fit(dc, _text, _font, w * 2 / 3),
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }
}

class HebItem extends WatchUi.CustomMenuItem {
    private var _text as String;
    private var _color;
    private var _font;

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
        dc.drawText(w / 2, h / 2, _font, Ui.fit(dc, _text, _font, w * 5 / 6),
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
        if (id == :refresh) {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            _view.refresh();
        } else if (id == :timeline) {
            var t = new TimelineView();
            WatchUi.switchToView(t, new TimelineDelegate(t), WatchUi.SLIDE_LEFT);
        } else if (id == :prefs) {
            WatchUi.switchToView(HebMenu.prefs(0), new KakasMenuDelegate(_view, _depth), WatchUi.SLIDE_LEFT);
        } else if (id == :alert || id == :skip || id == :brief) {
            // Change it, then show the menu again with the new value.
            var s = Application.Storage;
            var focus = 0;
            if (id == :alert) {
                var l = Store.alertLead();
                s.setValue("sAlert", l == 0 ? 5 : (l == 5 ? 10 : (l == 10 ? 15 : 0)));
            } else if (id == :skip) {
                s.setValue("sSkip", !Store.skipOn());
                focus = 1;
            } else {
                s.setValue("sBrief", !Store.briefOn());
                focus = 2;
            }
            Alerts.scheduleNext();
            Ui.version++;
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
