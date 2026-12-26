// The glance, in the watch's list of them: the name of the event on now, how long is left and a
// bar of how much of it has passed; else the next event, and in how long. Two at once: a line
// for each if the names fit, else the other one's name under the first. With no event: that, and what is open.
// The older watches have their own, smaller one: GlanceSmall.mc.
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

(:glance, :fullcolor)
class KakasGlance extends WatchUi.GlanceView {
    private const NOW = 0x5BD67A;
    private const NEXT = 0x4FA3FF;
    private const WARN = 0xFF8A65;
    private const R = Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER;

    private var _font;
    private var _bold;
    private var _timer = null;
    private var _minute = -1;

    function initialize() {
        GlanceView.initialize();
        _font = WatchUi.loadResource(Rez.Fonts.HebG);
        _bold = WatchUi.loadResource(Rez.Fonts.HebGB);
    }

    // The minutes left go down while the glance is on the screen.
    function onShow() as Void {
        if (_timer == null) {
            _timer = new Timer.Timer();
            _timer.start(method(:tick), 5000, true);
        }
    }

    function onHide() as Void {
        if (_timer != null) {
            _timer.stop();
            _timer = null;
        }
    }

    function tick() as Void {
        if (Store.nowMinutes() != _minute) {
            WatchUi.requestUpdate();
        }
    }

    function onUpdate(dc as Dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.clear();
        if (dc has :setAntiAlias) {
            dc.setAntiAlias(true);
        }
        var now = Store.nowMinutes();
        _minute = now;
        var sum = Store.glance();
        var today = sum != null && Store.linked() && Store.today().equals(sum.get("day"));
        var ev = today ? Store.events(sum) : [];
        var top = Store.current(ev, now);
        if (top.size() == 0) {
            words(dc, sum);
        } else {
            var a = ev[top[0]] as Array;
            var b = top.size() > 1 ? ev[top[1]] as Array : null;
            if (Store.old(sum)) {
                one(dc, a, now, updated(sum), WARN);
            } else if (b == null || !two(dc, a, b, now)) {
                one(dc, a, now, b == null ? null : "+ " + b[2], Graphics.COLOR_LT_GRAY);
            }
        }
    }

    // All lines end at the same place on the right: where the highest one has to.
    private function text(dc as Dc, x as Number, y as Number, font, s as String, color as Number, just as Number) as Void {
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y, font, s, just);
    }

    private function updated(sum) as String {
        return "עודכן " + (sum as Dictionary).get("upd");
    }

    // No event to show: why, and what is open.
    private function words(dc as Dc, sum) as Void {
        var h = dc.getHeight();
        var second = "";
        if (sum != null && Store.linked() && Store.today().equals(sum.get("day"))) {
            second = Store.old(sum) ? updated(sum) : counts(sum);
        }
        var first = Store.nextLine(sum);
        var row = dc.getFontHeight(_font) * 35 / 41;
        var n = second.length() > 0 ? 1 : 0;
        var r = right(dc.getWidth(), h / 2 - n * row / 2);
        var lines = Rtl.few(dc, first, _font, r, 2);
        n += lines.size();
        var y = h / 2 - (n - 1) * row / 2;
        if (lines.size() > 1) {     // the first line is higher up: less room
            r = right(dc.getWidth(), y);
            lines = Rtl.few(dc, first, _font, r, 2);
        }
        for (var i = 0; i < lines.size(); i++) {
            text(dc, r, y, _font, lines[i], Graphics.COLOR_WHITE, R);
            y += row;
        }
        if (second.length() > 0) {
            if (Rtl.split(dc, second, _font, r, 2).size() > 1) {
                second = "פתוחים: " + Store.total(sum);
            }
            text(dc, r, y, _font, Rtl.fit(dc, second, _font, r), Store.old(sum) ? WARN : Graphics.COLOR_LT_GRAY, R);
        }
    }

    // How much is open: "פניות 1 · סקרים 3", or "אין משהו פתוח". Here and not in Store, since the
    // older watches have no room for it.
    private function counts(sum) as String {
        var parts = [] as Array<String>;
        if (Store.num(sum, "inq") > 0) {
            parts.add("פניות " + Store.num(sum, "inq"));
        }
        if (Store.num(sum, "lt") > 0) {
            parts.add("משימות " + Store.num(sum, "lt"));
        }
        if (Store.num(sum, "dt") > 0) {
            parts.add("הגשות " + Store.num(sum, "dt"));
        }
        if (Store.num(sum, "mb") > 0) {
            parts.add("משובים " + Store.num(sum, "mb"));
        }
        if (Store.num(sum, "pl") > 0) {
            parts.add("סקרים " + Store.num(sum, "pl"));
        }
        if (Store.num(sum, "fm") > 0) {
            parts.add("טפסים " + Store.num(sum, "fm"));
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

    // "עוד 38 דק׳ לסיום" or "בעוד 12 דק׳ · 11:17", as much of it as fits.
    private function left(dc as Dc, e as Array, now as Number, width as Number) as String {
        var end = Store.end(e);
        var start = Store.minutes(e[0]);
        if (start <= now && end < 0) {
            return Rtl.fit(dc, "עכשיו", _font, width);
        }
        var span = Store.span((start > now ? start : end) - now);
        var s = (start > now ? "בעוד " : "עוד ") + span;
        var more = s + (start > now ? " · " + e[0] : " לסיום");
        if (dc.getTextWidthInPixels(Rtl.unglue(more), _font) <= width) {
            s = more;
        } else if (dc.getTextWidthInPixels(Rtl.unglue(s), _font) > width) {
            s = span;
        }
        return Rtl.fit(dc, s, _font, width);
    }

    private function one(dc as Dc, e as Array, now as Number, note as String?, color as Number) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var on = Store.isNow(e, now);
        var start = Store.minutes(e[0]);
        var end = Store.end(e);
        var row = dc.getFontHeight(_font) * 34 / 41;
        var bar = note == null && on && end > start ? row / 2 : 0;
        var last = note != null ? row : bar;
        var name = e[2] as String;
        // The name bold on one line, else on two, where the bar gives its place to it.
        var y = (h - 2 * row - last) / 2 + row / 2;
        var r = right(w, y);
        var lines = [] as Array<String>;
        var font = _bold;
        if (Rtl.split(dc, name, _bold, r, 2).size() <= 1) {
            lines.add(Rtl.fit(dc, name, _bold, r));
        } else {
            font = _font;
            if (note == null) {
                bar = 0;
                y = (h - 3 * row) / 2 + row / 2;
                r = right(w, y);
            }
            lines = Rtl.few(dc, name, _font, r, note == null ? 2 : 1);
        }
        for (var i = 0; i < lines.size(); i++) {
            text(dc, r, y, font, lines[i], Graphics.COLOR_WHITE, R);
            y += row;
        }
        text(dc, r, y, _font, left(dc, e, now, r), on ? NOW : NEXT, R);
        y += row;
        if (note != null) {
            text(dc, r, y, _font, Rtl.fit(dc, note, _font, r), color, R);
        } else if (bar > 0) {
            // Fills from the right, as Hebrew reads.
            var t = h / 17;
            var full = r * (now - start) / (end - start);
            y += bar / 2 - row / 2;
            dc.setColor(0x2C5A3C, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(0, y, r, t, t / 2);
            if (full >= t) {
                dc.setColor(NOW, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(r - full, y, full, t, t / 2);
            }
        }
    }

    // The name at the right, how long is left (or until it starts) at the left. False, and
    // nothing drawn, if a name has to be cut for it.
    private function two(dc as Dc, a as Array, b as Array, now as Number) as Boolean {
        var h = dc.getHeight();
        var row = dc.getFontHeight(_font) * 38 / 41;
        var r = right(dc.getWidth(), h / 2 - row / 2);
        for (var i = 0; i < 4; i++) {   // first both are measured, then drawn
            var e = i % 2 == 0 ? a : b;
            var y = h / 2 + (2 * (i % 2) - 1) * row / 2;
            var on = Store.isNow(e, now);
            var end = Store.end(e);
            var s = on ? (end < 0 ? "" : Store.span(end - now)) : Store.span(Store.minutes(e[0]) - now);
            s = Rtl.fit(dc, s, _font, r);
            var tw = s.length() > 0 ? dc.getTextWidthInPixels(s, _font) + h / 12 : 0;
            if (i < 2) {
                if (Rtl.split(dc, e[2] as String, _font, r - tw, 2).size() > 1) {
                    return false;
                }
                continue;
            }
            text(dc, 0, y, _font, s, on ? NOW : NEXT, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
            text(dc, r, y, _font, Rtl.fit(dc, e[2] as String, _font, r - tw), Graphics.COLOR_WHITE, R);
        }
        return true;
    }

    // Where a row centred at `y` can end on the right and still be seen whole: the round
    // screen's edge a few pixels above the row's middle (where the letters' tops are).
    // The glance's place on the screen is the device's: these are from its simulator
    // files; another device is taken to have the glance end at the screen's right edge.
    private function right(w as Number, y as Number) as Number {
        var ds = System.getDeviceSettings();
        if (ds.screenShape == System.SCREEN_SHAPE_RECTANGLE) { // Venu Sq 2: no round edge
            return w;
        }
        var sw = ds.screenWidth;
        var x0 = sw - w;
        var y0 = 4;
        // Watches with the same screen are told apart by the glance's width.
        if (sw == 454) {                 // Forerunner 965
            x0 = 132;
            y0 = 2;
        } else if (sw == 416 && w == 275) { // Forerunner 265
            x0 = 112;
            y0 = 0;
        } else if (sw == 416) {          // Venu 2
            x0 = 128;
            y0 = 8;
        } else if (sw == 390 && w == 260) { // vivoactive 5
            x0 = 120;
            y0 = 3;
        } else if (sw == 390 && w == 274) { // vivoactive 6
            x0 = 97;
            y0 = 4;
        } else if (sw == 390 && w == 261) { // Forerunner 165
            x0 = 110;
            y0 = 0;
        } else if (sw == 390) {          // Forerunner 70 and 170 (257 wide)
            x0 = 114;
            y0 = 2;
        } else if (sw == 360 && w == 240) { // Forerunner 265S
            x0 = 102;
            y0 = 0;
        } else if (sw == 360) {          // Venu 2S (249 wide)
            x0 = 111;
            y0 = 7;
        }
        return edge(w, sw, x0, y0 + y);
    }

    // The round edge at the screen's height `y`, in the glance's own x.
    private function edge(w as Number, sw as Number, x0 as Number, y as Number) as Number {
        var r = sw / 2.0;
        var dy = r - (y - 6);
        var x = r + Math.sqrt(r * r - dy * dy) - x0 - 4;
        return x < w ? x.toNumber() : w;
    }
}
