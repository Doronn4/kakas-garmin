// The app's first screen: pairing while the watch has no token, else the home screen: a big
// card with the event on now (or next), which opens the day's schedule (ScheduleView), and
// two tiles (what is open, messages), which open their own screens (SectionView).
// This view also does the talking to the server: the summary, pairing and unpairing.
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

    function load() as Void {
        if (fs == null) {
            fs = WatchUi.loadResource(Rez.Fonts.HebS);
            fl = WatchUi.loadResource(Rez.Fonts.HebL);
            fxl = WatchUi.loadResource(Rez.Fonts.HebXL);
        }
    }

    // Smooth edges for circles, lines and rounded corners: off unless asked for on every draw.
    function smooth(dc as Dc) as Void {
        if (Palette.SMOOTH && dc has :setAntiAlias) {
            dc.setAntiAlias(true);
        }
    }

    // Is the summary today's? If not, nothing in it is on now, or over.
    function live() as Boolean {
        var sum = Store.summary();
        return sum != null && Store.today().equals(sum.get("day"));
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
    private var _status = null;  // an error, or "loading", instead of / above the data
    private var _pair = null;    // the server's answer to pair/start
    private var _timer = null;
    private var _busy = false;
    private var _last = 0;       // when the summary was last asked for (seconds)
    private var _focus = 0;      // the tile picked with the buttons
    private var _tiles = [];     // [top, bottom] of each tile, for taps
    private var _direct = null;  // the direct build's fetch (Direct.mc) while it runs
    private var _clock = null;   // redraws, for the time and the minutes left
    private var _menu = null;    // the schedule, while it is open: a new summary refills it

    function initialize() {
        View.initialize();
        Ui.load();
    }

    function onShow() as Void {
        _menu = null;
        if (_clock == null) {
            // Runs while the app is open, so the schedule's minutes count down as well.
            _clock = new Timer.Timer();
            _clock.start(method(:tick), 15000, true);
        }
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

    function tick() as Void {
        WatchUi.requestUpdate();
    }

    // A new summary, or an error: every open screen is out of date.
    function changed() as Void {
        Ui.version++;
        if (_menu != null) {
            (_menu as ScheduleMenu).fill();
        }
        WatchUi.requestUpdate();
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
        if (Store.summary() == null) {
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
            _status = null;
        } else if (code == 401) {
            Store.setToken(null);
            startPairing();
            return;
        } else {
            _status = errorText(code);
        }
        changed();
    }

    // The direct build's fetch is done: Direct saved the summary itself.
    function onDirect(err as String?) as Void {
        _busy = false;
        _direct = null;
        _status = err;
        changed();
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
            Store.schedule();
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
        return _pair == null && Store.summary() != null;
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
        var sum = Store.summary();
        _tiles = [];

        if (sum == null) {
            // Nothing to show yet: the problem (or "loading") in the middle, in full.
            dc.setColor(Ui.ACCENT, Graphics.COLOR_TRANSPARENT);
            dc.drawText(cx, k * 70 / 454, Ui.fl, Rtl.line("קקסיה"), c);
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

        // On top the time, or in its place a problem or how old the data is (orange).
        var clock = System.getClockTime();
        var st = clock.hour.format("%02d") + ":" + clock.min.format("%02d");
        var color = Graphics.COLOR_LT_GRAY;
        if (_busy) {
            st = "מרענן…";
        } else if (_status != null) {
            st = _status;
            color = Ui.WARN;
        } else if (Store.old(sum)) {
            st = "לא עודכן מאז " + sum.get("upd");
            color = Ui.WARN;
        }
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, k * 36 / 454, Ui.fs, Rtl.fit(dc, st, Ui.fs, k * 220 / 454), c);

        // The card of the event, then the two tiles.
        drawEvent(dc, sum, k * 62 / 454, k * 182 / 454);
        var open = Store.num(sum, "inq") + Store.num(sum, "lt") + Store.num(sum, "dt") + Store.num(sum, "mb") + Store.num(sum, "pl") + Store.num(sum, "fm");
        var th = k * 62 / 454;
        drawTile(dc, 1, k * 252 / 454, th, "לטיפול", open);
        drawTile(dc, 2, k * 322 / 454, th, "הודעות", Store.list(sum, "msg").size());
    }

    // A card's half width: what the round screen allows at the card's far edge. A rectangle
    // (the Venu Sq 2) has no edge to keep clear of.
    private function half(dc as Dc, y0 as Number, y1 as Number) as Number {
        var k = dc.getHeight();
        var cy = k / 2;
        var r = dc.getWidth() / 2;
        var d = 0;
        if (System.getDeviceSettings().screenShape != System.SCREEN_SHAPE_RECTANGLE) {
            d = (y0 - cy).abs() > (y1 - cy).abs() ? (y0 - cy).abs() : (y1 - cy).abs();
        }
        var h = Math.sqrt(r * r - d * d).toNumber() - k * 12 / 454;
        return h > k * 178 / 454 ? k * 178 / 454 : h;
    }

    // Card `i` from y0, `h` high; the one picked with the buttons has an outline.
    private function drawCard(dc as Dc, i as Number, y0 as Number, h as Number, rad as Number, fill as Number, line as Number) as Number {
        var cx = dc.getWidth() / 2;
        var hw = half(dc, y0, y0 + h);
        _tiles.add([y0, y0 + h]);
        dc.setColor(fill, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(cx - hw, y0, 2 * hw, h, rad);
        if (i == _focus) {
            dc.setColor(line, Graphics.COLOR_TRANSPARENT);
            dc.setPenWidth(3);
            dc.drawRoundedRectangle(cx - hw, y0, 2 * hw, h, rad);
            dc.setPenWidth(1);
        }
        return hw;
    }

    // The event on now: its name, when it ends, how long is left, and a bar of how much of it
    // has passed. With none on, the next one, and in how long it starts. Two at once: drawPair.
    private function drawEvent(dc as Dc, sum as Dictionary, y0 as Number, h as Number) as Void {
        var k = dc.getHeight();
        var cx = dc.getWidth() / 2;
        var now = Store.nowMinutes();
        var ev = Store.today().equals(sum.get("day")) ? Store.events(sum) : [];
        var top = Store.current(ev, now);
        var on = top.size() > 0 && Store.isNow(ev[top[0]] as Array, now);
        var hw = drawCard(dc, 0, y0, h, k * 26 / 454, on ? Palette.CARD_NOW : Palette.CARD, on ? Ui.NOW : Ui.ACCENT);
        var pad = k * 16 / 454;
        var tw = 2 * (hw - pad);
        var tr = cx + hw - pad;
        var just = Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER;
        if (top.size() == 0) {
            // No more today, or no news of today yet: the glance's words for it.
            dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
            var lines = Rtl.wrap(dc, Store.nextLine(sum), Ui.fs, tw);
            var lh = dc.getFontHeight(Ui.fs) * 38 / 45;
            for (var j = 0; j < lines.size(); j++) {
                dc.drawText(cx, y0 + h / 2 + (2 * j + 1 - lines.size()) * lh / 2, Ui.fs, lines[j], Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            }
            return;
        }
        if (top.size() > 1) {
            drawPair(dc, ev, top, now, y0, h, tr, tw);
            return;
        }
        var e = ev[top[0]] as Array;
        var start = Store.minutes(e[0]);
        var end = Store.minutes(e[1]);
        var bar = on && end > start ? k * 24 / 454 : 0; // the bar, and the space over it

        // The name: large if it fits on a line, else small, on two lines if there is room.
        var row = dc.getFontHeight(Ui.fs) * 37 / 45;
        var big = dc.getFontHeight(Ui.fl) * 46 / 59;
        var name = e[2] as String;
        var lines = [] as Array<String>;
        var font = Ui.fl;
        var nh = big;
        if (Rtl.split(dc, name, Ui.fl, tw, 2).size() <= 1) {
            lines.add(Rtl.fit(dc, name, Ui.fl, tw));
        } else {
            font = Ui.fs;
            nh = row;
            lines = Rtl.few(dc, name, Ui.fs, tw, 4 * row + bar <= h ? 2 : 1);
        }
        var y = y0 + (h - bar - lines.size() * nh - 2 * row) / 2;
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        for (var j = 0; j < lines.size(); j++) {
            dc.drawText(tr, y + nh / 2, font, lines[j], just);
            y += nh;
        }
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(tr, y + row / 2, Ui.fs, Rtl.fit(dc, Schedule.when(dc, e, on, tw), Ui.fs, tw), just);
        y += row;
        dc.setColor(on ? Ui.NOW : Ui.ACCENT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(tr, y + row / 2, Ui.fs, Schedule.leftIn(dc, e, now, tw), just);
        if (bar > 0) {
            // Fills from the right, as Hebrew reads.
            var bh = k * 8 / 454;
            var by = y0 + h - k * 24 / 454;
            var full = tw * (now - start) / (end - start);
            dc.setColor(Palette.TRACK, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(tr - tw, by, tw, bh, bh / 2);
            if (full >= bh) {
                dc.setColor(Ui.NOW, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(tr - full, by, full, bh, bh / 2);
            }
        }
    }

    // Two events at once, one over the other: the name of each, and under it when it ends (at
    // the right) and how long is left (at the left); for two that start together, when they
    // start and in how long. "+1" by the second name: there are more, all in the schedule.
    private function drawPair(dc as Dc, ev as Array, top as Array<Number>, now as Number, y0 as Number, h as Number, tr as Number, tw as Number) as Void {
        var k = dc.getHeight();
        var right = Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER;
        var left = Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER;
        var pad = k * 6 / 454;
        var row = (h - 4 * pad) / 4;
        for (var i = 0; i < 2; i++) {
            var e = ev[top[i]] as Array;
            var on = Store.isNow(e, now);
            var y = y0 + pad + i * (h / 2 - pad / 2) + row / 2 + pad / 2;
            var w = tw;
            if (i == 1) {
                dc.setColor(on ? Palette.TRACK : Palette.DIM, Graphics.COLOR_TRANSPARENT);
                dc.fillRectangle(tr - tw, y0 + h / 2 - 1, tw, 2);
                if (top.size() > 2) {
                    var more = "+" + (top.size() - 2);
                    w -= dc.getTextWidthInPixels(more, Ui.fs) + pad;
                    dc.setColor(Ui.ACCENT, Graphics.COLOR_TRANSPARENT);
                    dc.drawText(tr - tw, y, Ui.fs, more, left);
                }
            }
            dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
            dc.drawText(tr, y, Ui.fs, Rtl.fit(dc, e[2] as String, Ui.fs, w), right);
            y += row;
            var end = Store.minutes(e[1]);
            var a = on ? (end >= 0 ? Schedule.times(["", e[1]]) : "עכשיו") : e[0] as String;
            var b = on ? (end >= 0 ? Ui.span(end - now) : "") : "בעוד " + Ui.span(Store.minutes(e[0]) - now);
            // Without "עד" or "בעוד" where the two would touch: the font is as large on a small screen.
            if (dc.getTextWidthInPixels(Rtl.unglue(a + b), Ui.fs) + 2 * pad > tw) {
                if (on) {
                    a = end >= 0 ? e[1] as String : a;
                } else {
                    b = Ui.span(Store.minutes(e[0]) - now);
                }
            }
            dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
            dc.drawText(tr, y, Ui.fs, Rtl.fit(dc, a, Ui.fs, tw), right);
            dc.setColor(on ? Ui.NOW : Ui.ACCENT, Graphics.COLOR_TRANSPARENT);
            dc.drawText(tr - tw, y, Ui.fs, Rtl.fit(dc, b, Ui.fs, tw), left);
        }
    }

    // The icon at the right (where Hebrew starts), then the name; the count at the left.
    private function drawTile(dc as Dc, i as Number, y0 as Number, th as Number, name as String, n as Number) as Void {
        var cx = dc.getWidth() / 2;
        var hw = drawCard(dc, i, y0, th, th / 3, i == _focus ? Palette.CARD_FOCUS : Palette.CARD, Ui.ACCENT);
        var iy = y0 + th / 2;
        var ix = cx + hw - th * 6 / 10;
        Ui.icon(dc, i, ix, iy, th * 26 / 100, Ui.ACCENT);
        if (n > 0) {
            Ui.badge(dc, cx - hw + th * 6 / 10, iy, th * 30 / 100, n, Ui.ACCENT);
        }
        var tr = ix - th * 6 / 10;
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(tr, iy, Ui.fl, Rtl.fit(dc, name, Ui.fl, tr - (cx - hw + th)), Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER);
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
        _view.open(_view.tileAt(evt.getCoordinates()[1]));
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

    // Refresh, prayers on or off, and disconnect, from the home screen (depth 0) or a section (depth 1).
    function settings(view as MainView, depth as Number) as Void {
        var items = [[:refresh, "רענון", null],
            [:prayers, Store.prayersHidden() ? "הצג תפילות" : "הסתר תפילות", null]];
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

    function initialize(font, text as String) {
        Drawable.initialize({});
        _font = font;
        _text = text;
    }

    function draw(dc as Dc) as Void {
        dc.setColor(Ui.ACCENT, Graphics.COLOR_TRANSPARENT);
        var w = dc.getWidth();
        dc.drawText(w / 2, dc.getHeight() * 2 / 3, _font, Rtl.fit(dc, _text, _font, w * 2 / 3),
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
        dc.drawText(w / 2, h / 2, _font, Rtl.fit(dc, _text, _font, w * 3 / 4),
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
        } else if (id == :prayers) {
            Store.hidePrayers(!Store.prayersHidden());
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            _view.changed();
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
