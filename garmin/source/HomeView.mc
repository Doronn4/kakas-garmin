// The home screen's drawing, in five styles the user picks from in the watch's menu:
// RING    how long is left in big digits, and a ring round the screen that empties with it
// LIST    rows like the watch's own list of glances
// DIAL    the day's events round a 12-hour clock face
// BLOCKS  the event on now on a colour that fills as it passes, and what is next under it
// CARDS   a card and two tiles: the plain one, for small screens with few colours
// All show the same: the event on now or next (or two at once), what is open, and messages.
// MainView holds the data and the input; here is only the drawing, and where a tap goes.
// Laid out for 416 px and scaled: x(), y() and p(). The fonts do not scale.
import Toybox.Application;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.WatchUi;

class Home {
    enum { RING, LIST, DIAL, BLOCKS, CARDS }
    static const REFRESHING = "מרענן…";

    private const C = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;
    private const R = Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER;
    private const L = Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER;
    private const SECOND = 0xFFB347;    // the second of two events, on the dial

    private var _dc as Dc?;
    private var _w = 0;
    private var _h = 0;
    private var _cx = 0;
    private var _cy = 0;
    private var _size = 0;       // the smaller side
    private var _circle = false; // the style is laid out in a circle, on a rectangle too
    private var _focus = 0;
    private var _hits = [];      // [part, x0, y0, x1, y1]: 0 the event, 1 open items, 2 messages

    private var _sum;
    private var _now = 0;
    private var _ev as Array = [];
    private var _top as Array<Number> = [] as Array<Number>;    // Store.current()
    private var _on = false;     // the first of them is on now (else it is the next one)

    // The style in use: the user's, else the ring on round screens with all the colours.
    static function style() as Number {
        var s = Application.Storage.getValue("style");
        if (s instanceof Number && s >= RING && s <= CARDS) {
            return s;
        }
        return Palette.SMOOTH && !Ui.rect ? RING : CARDS;
    }

    static function setStyle(s as Number) as Void {
        Application.Storage.setValue("style", s);
    }

    static function names() as Array<String> {
        return ["טבעת", "רשימה", "שעון יום", "עכשיו והבא", "כרטיסים"];
    }

    // What is at a tap: 0 the event, 1 open items, 2 messages, or -1.
    function at(px as Number, py as Number) as Number {
        for (var i = 0; i < _hits.size(); i++) {
            var t = (_hits as Array)[i] as Array<Number>;
            if (px >= t[1] && px < t[3] && py >= t[2] && py < t[4]) {
                return t[0];
            }
        }
        return -1;
    }

    function clear() as Void {
        _hits = [];
    }

    // `note`: a short problem to show in the clock's place, or null.
    function draw(dc as Dc, sum as Dictionary, note as String?, focus as Number) as Void {
        _dc = dc;
        _w = dc.getWidth();
        _h = dc.getHeight();
        _cx = _w / 2;
        _cy = _h / 2;
        _size = _w < _h ? _w : _h;
        _focus = focus;
        _hits = [];
        _sum = sum;
        _now = Store.nowMinutes();
        _ev = Store.today().equals(sum.get("day")) ? Store.events(sum) : [];
        _top = Store.current(_ev, _now);
        _on = _top.size() > 0 && Store.isNow(_ev[_top[0]] as Array, _now);
        var s = style();
        _circle = !Ui.rect || s == RING || s == DIAL;
        if (s == RING) {
            ring(note);
        } else if (s == LIST) {
            rows(note);
        } else if (s == DIAL) {
            dial(note);
        } else if (s == BLOCKS) {
            blocks(note);
        } else {
            cards(note);
        }
        _dc = null;
    }

    // ---------- helpers ----------

    private function p(n as Number) as Number {
        return n * _size / 416;
    }

    private function x(n as Number) as Number {
        return _cx + (n - 208) * _size / 416;
    }

    private function y(n as Number) as Number {
        return _circle ? _cy + (n - 208) * _size / 416 : n * _h / 416;
    }

    // The width a line of text `font` high can take at height `yy`, inside a circle `r` round
    // the middle (the ring's inside, or the screen's edge); on a rectangle, inside its sides.
    private function room(yy as Number, font, r as Number) as Number {
        if (!_circle) {
            return 2 * r - p(24);
        }
        var d = (yy - _cy).abs() + (_dc as Dc).getFontHeight(font) / 4;
        return d >= r ? 0 : (2 * Math.sqrt(r * r - d * d)).toNumber() - p(16);
    }

    private function text(xx as Number, yy as Number, font, s as String, color as Number, just as Number) as Void {
        var dc = _dc as Dc;
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawText(xx, yy, font, s, just);
    }

    // One line in the middle, cut to the room there is.
    private function mid(yy as Number, font, s as String, color as Number, r as Number) as Void {
        text(_cx, yy, font, Rtl.fit(_dc as Dc, s, font, room(yy, font, r)), color, C);
    }

    // Orange, but not for "refreshing": nothing is wrong.
    private function warn(note as String) as Number {
        return note.equals(REFRESHING) ? Graphics.COLOR_LT_GRAY : Ui.WARN;
    }

    // The time, or in its place what is wrong (orange).
    private function clock(yy as Number, note as String?, color as Number, r as Number) as Void {
        if (note != null) {
            var s = note as String;
            // "עודכן 10:20" where there is no room for it: only the hour.
            if (s.find(":") != null && (_dc as Dc).getTextWidthInPixels(s, Ui.fs) > room(yy, Ui.fs, r)) {
                s = s.substring((s.find(" ") as Number) + 1, s.length()) as String;
            }
            mid(yy, Ui.fs, s, warn(s), r);
            return;
        }
        var c = System.getClockTime();
        text(_cx, yy, Ui.fs, c.hour.format("%02d") + ":" + c.min.format("%02d"), color, C);
    }

    // An event's name in the middle: large on a line, else small, on two lines if need be (not
    // on small screens, where the second would be on what is under it).
    private function title(yy as Number, name as String, r as Number) as Void {
        var dc = _dc as Dc;
        var w = room(yy, Ui.fl, r);
        if (Rtl.split(dc, name, Ui.fl, w, 2).size() <= 1) {
            text(_cx, yy, Ui.fl, Rtl.fit(dc, name, Ui.fl, w), Graphics.COLOR_WHITE, C);
            return;
        }
        var row = dc.getFontHeight(Ui.fs) * 33 / 45;
        var one = Palette.SMOOTH && _size < 390;
        var lines = Rtl.few(dc, name, Ui.fs, room(one ? yy : yy - row / 2, Ui.fs, r), one ? 1 : 2);
        for (var i = 0; i < lines.size(); i++) {
            text(_cx, yy + (2 * i + 1 - lines.size()) * row / 2, Ui.fs, lines[i], Graphics.COLOR_WHITE, C);
        }
    }

    // No more events today, or no news of today yet: the glance's words for it.
    private function nothing(yy as Number, r as Number) as Void {
        var dc = _dc as Dc;
        var lines = Rtl.wrap(dc, Store.nextLine(_sum), Ui.fs, room(yy, Ui.fs, r) - p(30));
        var lh = dc.getFontHeight(Ui.fs) * 38 / 45;
        for (var i = 0; i < lines.size(); i++) {
            text(_cx, yy + (2 * i + 1 - lines.size()) * lh / 2, Ui.fs, lines[i], Graphics.COLOR_LT_GRAY, C);
        }
    }

    private function event(i as Number) as Array {
        return _ev[_top[i]] as Array;
    }

    private function more() as String {
        return _top.size() > 2 ? "+" + (_top.size() - 2) : "";
    }

    // Minutes to the event's end, or to its start if it is not on yet; -1: it has no end.
    private function left(e as Array) as Number {
        var end = Store.minutes(e[1]);
        return _on ? (end < 0 ? -1 : end - _now) : Store.minutes(e[0]) - _now;
    }

    private function leftText(e as Array) as String {
        var n = left(e);
        return n < 0 ? "עכשיו" : (_on ? "" : "בעוד ") + Ui.span(n);
    }

    // "עד 09:45 · אולם 2"; before it starts, "10:00 עד 11:30".
    private function when(e as Array, yy as Number, r as Number) as String {
        return Schedule.when(_dc as Dc, e, _on, room(yy, Ui.fs, r));
    }

    // One of two events: its name, and under it how long is left and the hour it ends (or
    // starts). "+1" by the second name: there are more, all in the schedule.
    private function half(i as Number, y1 as Number, y2 as Number, color as Number, gray as Number, r as Number) as Void {
        var dc = _dc as Dc;
        var e = event(i);
        var w = room(y1, Ui.fs, r);
        var plus = i == 1 ? more() : "";
        var pw = plus.length() > 0 ? dc.getTextWidthInPixels(plus, Ui.fs) + p(10) : 0;
        var name = Rtl.fit(dc, e[2] as String, Ui.fs, w - pw);
        text(_cx + pw / 2, y1, Ui.fs, name, Graphics.COLOR_WHITE, C);
        if (pw > 0) {
            text(_cx + pw / 2 - dc.getTextWidthInPixels(name, Ui.fs) / 2 - p(10), y1, Ui.fs, plus, Ui.ACCENT, R);
        }
        var a = Rtl.unglue(leftText(e));
        var hour = _on ? e[1] : e[0];
        // The hour is left of the rest, as Hebrew reads: its dot is at its right end.
        var b = left(e) >= 0 && hour instanceof String ? hour + " · " : "";
        var wa = dc.getTextWidthInPixels(a, Ui.fl);
        var wb = dc.getTextWidthInPixels(b, Ui.fs);
        if (wa + wb > room(y2, Ui.fl, r)) {
            b = "";
            wb = 0;
        }
        var right = _cx + (wa + wb) / 2;
        text(right, y2, Ui.fl, Rtl.line(a), color, R);
        text(right - wa, y2, Ui.fs, b, gray, R);
    }

    private function openCount() as Number {
        return Store.num(_sum, "inq") + Store.num(_sum, "lt") + Store.num(_sum, "dt") + Store.num(_sum, "mb") + Store.num(_sum, "pl") + Store.num(_sum, "fm");
    }

    // The bottom of most styles: how much is open and how many messages, each under half of
    // the screen's bottom, so a finger finds them. All above it opens the schedule.
    private function foot(yy as Number) as Void {
        var dc = _dc as Dc;
        var from = yy - p(36);
        _hits = [[0, 0, 0, _w, from], [1, 0, from, _cx, _h], [2, _cx, from, _w, _h]];
        var n = [openCount(), Store.list(_sum, "msg").size()] as Array<Number>;
        var r = p(13);
        var gap = p(9);
        for (var i = 0; i < 2; i++) {
            var s = n[i] > 99 ? "99" : n[i].toString();
            var tw = dc.getTextWidthInPixels(s, Ui.fs);
            var all = 2 * r + gap + tw;
            var c = x(i == 0 ? 153 : 263);
            if (_focus == i + 1) {
                var hh = dc.getFontHeight(Ui.fs) * 40 / 45;
                dc.setColor(Palette.CARD_FOCUS, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(c - all / 2 - p(13), yy - hh / 2, all + 2 * p(13), hh, hh / 2);
            }
            var color = n[i] == 0 ? Palette.DIM : (i == 0 ? Ui.ACCENT : SECOND);
            // The icons are at the outer sides.
            var ix = i == 0 ? c - all / 2 + r : c + all / 2 - r;
            Ui.icon(dc, i + 1, ix, yy, r, color);
            text(i == 0 ? c + all / 2 : c - all / 2, yy, Ui.fs, s, n[i] == 0 ? Palette.DIM : Graphics.COLOR_WHITE, i == 0 ? R : L);
        }
    }

    // An arc from hour angle `a` to `b` (degrees from 12 o'clock, clockwise).
    private function arc(r as Number, pen as Number, a as Numeric, b as Numeric, color as Number) as Void {
        var dc = _dc as Dc;
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(pen);
        if (b - a >= 360) {
            dc.drawCircle(_cx, _cy, r);
        } else if (b > a) {
            var from = (450 - a.toNumber() % 360) % 360;
            var to = (450 - b.toNumber() % 360) % 360;
            if (from != to) {
                dc.drawArc(_cx, _cy, r, Graphics.ARC_CLOCKWISE, from, to);
            }
        }
        dc.setPenWidth(1);
    }

    private function polar(r as Numeric, a as Numeric) as Array<Number> {
        var t = Math.toRadians(a - 90);
        return [_cx + Math.round(r * Math.cos(t)).toNumber(), _cy + Math.round(r * Math.sin(t)).toNumber()] as Array<Number>;
    }

    // ---------- RING ----------

    // How much of the ring event `i` still has: what is left of it, or of the hour before it.
    private function part(i as Number) as Float {
        var e = event(i);
        var n = left(e);
        if (n < 0) {
            return 1.0;
        }
        var all = _on ? Store.minutes(e[1]) - Store.minutes(e[0]) : 60;
        return all <= 0 || n >= all ? 1.0 : n.toFloat() / all;
    }

    private function hoop(r as Number, pen as Number, share as Float, color as Number, back as Number) as Void {
        var dc = _dc as Dc;
        arc(r, pen, 0, 360, back);
        if (share <= 0) {
            return;
        }
        arc(r, pen, 0, share * 360, color);
        if (share < 1) {
            // Round ends.
            dc.fillCircle(_cx, _cy - r, pen / 2);
            var q = polar(r, (share * 360).toNumber());
            dc.fillCircle(q[0], q[1], pen / 2);
        }
    }

    private function ring(note as String?) as Void {
        var two = _top.size() > 1;
        var pen = p(two && _on ? 12 : 14);
        var r = _size / 2 - pen / 2 - p(3);
        var main = _on ? Ui.NOW : Ui.ACCENT;
        hoop(r, pen, _top.size() > 0 ? part(0) : 0.0, main, _on ? Palette.RING : Palette.RING2);
        var in = r - pen / 2;
        if (two && _on) {
            r -= pen + p(5);
            hoop(r, pen, part(1), Ui.ACCENT, Palette.RING2);
            in = r - pen / 2;
        }
        clock(y(two ? 58 : 54), note, Graphics.COLOR_LT_GRAY, in);
        if (_top.size() == 0) {
            nothing(y(190), in);
        } else if (two) {
            var dc = _dc as Dc;
            half(0, y(104), y(147), main, Graphics.COLOR_LT_GRAY, in);
            dc.setColor(Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(x(98), y(180), x(318) - x(98), 2);
            half(1, y(212), y(255), Ui.ACCENT, Graphics.COLOR_LT_GRAY, in);
        } else {
            var e = event(0);
            title(y(104), e[2] as String, in);
            var n = left(e);
            if (n < 0) {
                text(_cx, y(184), Ui.xl(), Rtl.line("עכשיו"), main, C);
            } else {
                var s = n < 60 ? n.toString() : (n / 60) + ":" + (n % 60).format("%02d");
                text(_cx, y(182), Ui.digits(), s, main, C);
                mid(y(244), Ui.fs, (n == 1 ? "דקה" : (n < 60 ? "דקות" : "שעות")) + (_on ? " לסיום" : " להתחלה"), main, in);
            }
            mid(y(286), Ui.fs, when(e, y(286), in), Graphics.COLOR_LT_GRAY, in);
        }
        foot(y(two ? 318 : 340));
    }

    // ---------- LIST ----------

    // The row picked with the buttons: a dark teal band, like the watch's own.
    private function band(y0 as Number, y1 as Number) as Void {
        var dc = _dc as Dc;
        if (!Palette.SMOOTH) {
            dc.setColor(Palette.CARD_FOCUS, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(0, y0, _w, y1 - y0);
            return;
        }
        for (var i = 0; i < 20; i++) {
            var v = 20 - i;     // from 0x0E3A47 at the left to nearly black at the right
            dc.setColor(((4 + v / 2) << 16) | ((16 + v * 21 / 10) << 8) | (22 + v * 49 / 20), Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(_w * i / 20, y0, _w / 20 + 1, y1 - y0);
        }
        dc.setColor(0x35D0E6, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(p(5));
        // By the round edge, where the row's middle has it.
        var d = (y0 + y1) / 2 - _cy;
        var at = Ui.rect ? p(6) : _cx - Math.sqrt(_cx * _cx - d * d).toNumber() + p(8);
        dc.drawLine(at + p(12), y0, at, y1);
        dc.setPenWidth(1);
    }

    // The end of y0..y1 that is farther from the middle: how far it is.
    private function far(y0 as Number, y1 as Number) as Number {
        var a = (y0 - _cy).abs();
        var b = (y1 - _cy).abs();
        return a > b ? a : b;
    }

    private function disc(xx as Number, yy as Number, kind as Number, fill as Number) as Void {
        var dc = _dc as Dc;
        dc.setColor(fill, Graphics.COLOR_TRANSPARENT);
        dc.fillCircle(xx, yy, p(25));
        Ui.icon(dc, kind, xx, yy, p(12), Graphics.COLOR_WHITE);
    }

    private function rows(note as String?) as Void {
        var dc = _dc as Dc;
        var y0 = y(66);
        var y1 = y(244);
        var y2 = y(314);
        var y3 = y(382);
        _hits = [[0, 0, 0, _w, y1], [1, 0, y1, _w, y2], [2, 0, y2, _w, _h]];
        band(_focus == 0 ? y0 : (_focus == 1 ? y1 : y2), _focus == 0 ? y1 : (_focus == 1 ? y2 : y3));
        clock(y(38), note, Graphics.COLOR_LT_GRAY, _size / 2);
        var tr = x(322);
        var tl = x(66);
        var main = _on ? Ui.NOW : Ui.ACCENT;
        var fill = _on ? 0x1E7A3C : 0x1D4E89;
        if (_top.size() == 0) {
            nothing((y0 + y1) / 2, _size / 2);
        } else if (_top.size() > 1) {
            for (var i = 0; i < 2; i++) {
                var e = event(i);
                var yy = y(i == 0 ? 92 : 178);
                var row = y(38);
                disc(x(360), yy + row / 2, 0, fill);
                var w = tr - (i == 0 ? x(92) : tl);
                var plus = i == 1 ? more() : "";
                if (plus.length() > 0) {
                    text(tl, yy, Ui.fs, plus, Ui.ACCENT, L);
                    w -= dc.getTextWidthInPixels(plus, Ui.fs) + p(8);
                }
                text(tr, yy, Ui.fs, Rtl.fit(dc, e[2] as String, Ui.fs, w), Graphics.COLOR_WHITE, R);
                sides(e, tr, tr - tl, yy + row, p(10));
            }
            dc.setColor(_focus == 0 ? 0x37525A : Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(tl, y(155), tr - tl, 2);
        } else {
            var e = event(0);
            var w = tr - tl;
            var row = dc.getFontHeight(Ui.fs) * 36 / 45;
            var big = Rtl.split(dc, e[2] as String, Ui.fl, tr - x(80), 2).size() <= 1;
            var lines = big ? [Rtl.fit(dc, e[2] as String, Ui.fl, tr - x(80))] as Array<String> : Rtl.few(dc, e[2] as String, Ui.fs, w - p(12), 2);
            var bar = part(0) < 1 && _on ? p(18) : 0;
            var yy = (y0 + y1 - bar - (lines.size() + 2) * row) / 2 + row / 2;
            disc(x(360), (y0 + y1) / 2, 0, fill);
            if (big) {
                yy -= row / 8;
            }
            for (var i = 0; i < lines.size(); i++) {
                text(tr, yy, big ? Ui.fl : Ui.fs, lines[i], Graphics.COLOR_WHITE, R);
                yy += row;
            }
            if (big) {
                yy += row / 6;
            }
            text(tr, yy, Ui.fs, Rtl.fit(dc, Schedule.when(dc, e, _on, w), Ui.fs, w), Graphics.COLOR_LT_GRAY, R);
            yy += row;
            text(tr, yy, Ui.fs, Schedule.leftIn(dc, e, _now, w), main, R);
            if (bar > 0) {
                progress(tr, yy + row / 2 + p(5), w, p(7), 1 - part(0));
            }
        }
        line(1, (y1 + y2) / 2, 348, 306, 96, openCount(), 0x1D4E89, Ui.ACCENT, "לטיפול");
        line(2, (y2 + y3) / 2, 312, 270, 104, Store.list(_sum, "msg").size(), 0x8A5410, SECOND, "הודעות");
    }

    private function line(kind as Number, yy as Number, ix as Number, tx as Number, nx as Number, n as Number, fill as Number, color as Number, name as String) as Void {
        disc(x(ix), yy, kind, fill);
        var s = n > 99 ? "99" : n.toString();
        text(x(nx), yy, Ui.fl, s, n == 0 ? Palette.DIM : color, L);
        var w = x(tx) - x(nx) - (_dc as Dc).getTextWidthInPixels(s, Ui.fl) - p(6);
        var font = (_dc as Dc).getTextWidthInPixels(name, Ui.fl) <= w ? Ui.fl : Ui.fs;
        text(x(tx), yy, font, Rtl.fit(_dc as Dc, name, font, w), Graphics.COLOR_WHITE, R);
    }

    // A bar that fills from the right, as Hebrew reads.
    private function progress(tr as Number, yy as Number, w as Number, h as Number, share as Float) as Void {
        var dc = _dc as Dc;
        var full = (w * share).toNumber();
        dc.setColor(Palette.TRACK, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(tr - w, yy, w, h, h / 2);
        if (full >= h) {
            dc.setColor(Ui.NOW, Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(tr - full, yy, full, h, h / 2);
        }
    }

    // ---------- DIAL ----------

    // Minutes of the day to degrees on the 12-hour face.
    private function hand(m as Number) as Float {
        return (m % 720) / 2.0;
    }

    // An event on the face, as much of it as is within the hours the face shows: from two
    // hours ago to ten ahead, so no hour stands for two.
    private function slice(e as Array, r as Number, pen as Number, color as Number) as Void {
        var a = Store.minutes(e[0]);
        var b = Store.endOf(e);
        if (a < 0) {
            return;
        }
        a = a < _now - 120 ? _now - 120 : a;
        b = b > _now + 600 ? _now + 600 : b;
        if (b - a < 6) {
            return;
        }
        var from = hand(a + 720) + 1;
        arc(r, pen, from, from + (b - a) / 2.0 - 2, color);
    }

    private function dial(note as String?) as Void {
        var dc = _dc as Dc;
        var pen = p(22);
        var r = _size / 2 - pen / 2 - p(4);
        var two = _top.size() > 1;
        arc(r, pen, 0, 360, Palette.DIAL);
        for (var i = 0; i < _ev.size(); i++) {
            if (_on && (i == _top[0] || (two && i == _top[1]))) {
                continue;
            }
            var e = _ev[i] as Array;
            slice(e, r, pen, Store.isOver(e, _now) ? Palette.DIAL_OVER : (Store.isNow(e, _now) ? Ui.NOW : Ui.ACCENT));
        }
        if (_on && two) {
            // The two on now side by side, in two colours.
            arc(r, pen, hand(_now) - 1, hand(_now) + 1, Palette.DIAL);
            slice(event(0), r + pen / 4 + 1, pen / 2 - 1, Ui.NOW);
            slice(event(1), r - pen / 4 - 1, pen / 2 - 1, SECOND);
        } else if (_on) {
            slice(event(0), r, pen, Ui.NOW);
        }
        var nr = r - pen / 2 - p(22);
        for (var h = 1; h <= 12; h++) {
            if (h == 6 && note != null) {
                continue;       // the note is there
            }
            if (h % 3 == 0) {
                var q = polar(nr, h * 30);
                text(q[0], q[1], Ui.fs, h.toString(), Palette.DIM, C);
            } else {
                var q = polar(nr + p(8), h * 30);
                dc.setColor(Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(q[0], q[1], p(3));
            }
        }
        var a = polar(r - pen / 2 - p(8), hand(_now));
        var b = polar(r + pen / 2, hand(_now));
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(p(12));
        dc.drawLine(a[0], a[1], b[0], b[1]);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.setPenWidth(p(6));
        dc.drawLine(a[0], a[1], b[0], b[1]);
        dc.setPenWidth(1);

        // Inside the numbers. The face is the clock, so only a problem is written.
        var in = nr - p(8);
        if (note != null) {
            mid(y(345), Ui.fs, note, warn(note), r - pen / 2);
        }
        var main = _on ? Ui.NOW : Ui.ACCENT;
        if (_top.size() == 0) {
            nothing(y(190), in);
        } else if (two) {
            half(0, y(112), y(152), main, Graphics.COLOR_LT_GRAY, in);
            dc.setColor(Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(x(118), y(182), x(298) - x(118), 2);
            half(1, y(210), y(250), _on ? SECOND : main, Graphics.COLOR_LT_GRAY, in);
        } else {
            var e = event(0);
            title(y(118), e[2] as String, in);
            var big = Rtl.unglue(leftText(e));
            var font = dc.getTextWidthInPixels(big, Ui.xl()) <= room(y(174), Ui.xl(), in) ? Ui.xl() : Ui.fl;
            text(_cx, y(174), font, Rtl.line(big), main, C);
            mid(y(222), Ui.fs, _on ? (left(e) < 0 ? "" : Schedule.times(["", e[1]])) : Schedule.times(e), Graphics.COLOR_LT_GRAY, in);
            mid(y(256), Ui.fs, Schedule.place(e), Graphics.COLOR_LT_GRAY, in);
        }
        foot(y(302));
    }

    // ---------- BLOCKS ----------

    // A colour across the screen from y0 to y1; the part of the event that passed is lighter,
    // from the right.
    private function block(i as Number, y0 as Number, y1 as Number, blue as Boolean) as Void {
        var dc = _dc as Dc;
        dc.setColor(blue ? Palette.BLOCK2 : Palette.BLOCK, Graphics.COLOR_TRANSPARENT);
        dc.fillRectangle(0, y0, _w, y1 - y0);
        var past = _on ? (_w * (1 - part(i))).toNumber() : 0;
        if (past > 0) {
            dc.setColor(blue ? Palette.BLOCK2_PAST : Palette.BLOCK_PAST, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(_w - past, y0, past, y1 - y0);
        }
    }

    // The first event that starts after those on top, or null.
    private function following() as Array? {
        var after = _on || _top.size() == 0 ? _now : Store.minutes(event(0)[0]);
        for (var i = 0; i < _ev.size(); i++) {
            var e = _ev[i] as Array;
            if (Store.minutes(e[0]) > after) {
                return e;
            }
        }
        return null;
    }

    private function blocks(note as String?) as Void {
        var r = _size / 2;
        var soft = _on ? 0xCFE9D6 : 0xCFE0F2;
        if (_top.size() == 0) {
            clock(y(44), note, Graphics.COLOR_LT_GRAY, r);
            nothing(y(180), r);
            foot(y(350));
            return;
        }
        if (_top.size() > 1) {
            block(0, 0, y(134), !_on);
            block(1, y(134) + p(3), y(248), true);
            clock(y(30), note, soft, r);
            half(0, y(65), y(105), Graphics.COLOR_WHITE, soft, r);
            half(1, y(166), y(210), Graphics.COLOR_WHITE, 0xCFE0F2, r);
        } else {
            var e = event(0);
            block(0, 0, y(238), !_on);
            clock(y(38), note, soft, r);
            title(y(92), e[2] as String, r);
            text(_cx, y(152), Ui.xl(), Rtl.line(Rtl.unglue(leftText(e))), Graphics.COLOR_WHITE, C);
            mid(y(205), Ui.fs, when(e, y(205), r), soft, r);
        }
        var f = following();
        if (f != null) {
            mid(y(270), Ui.fs, "הבא · " + f[0], Ui.ACCENT, r);
            mid(y(308), Ui.fs, f[2] as String, Graphics.COLOR_WHITE, r);
        } else {
            mid(y(288), Ui.fs, "אין עוד אירועים", Graphics.COLOR_LT_GRAY, r);
        }
        foot(y(356));
    }

    // ---------- CARDS ----------

    private function cards(note as String?) as Void {
        var k = _h;         // laid out for 454 px, scaled to the screen
        clock(k * 36 / 454, note, Graphics.COLOR_LT_GRAY, _size / 2);
        eventCard(k * 62 / 454, k * 182 / 454);
        var th = k * 62 / 454;
        tile(1, k * 252 / 454, th, "לטיפול", openCount());
        tile(2, k * 322 / 454, th, "הודעות", Store.list(_sum, "msg").size());
    }

    // Card `i` from y0, `h` high; the one picked with the buttons has an outline. Its half
    // width is what the round screen allows at its far edge.
    private function card(i as Number, y0 as Number, h as Number, rad as Number, fill as Number, color as Number) as Number {
        var dc = _dc as Dc;
        var d = Ui.rect ? 0 : far(y0, y0 + h);
        var hw = Math.sqrt(_cx * _cx - d * d).toNumber() - _h * 12 / 454;
        if (hw > _h * 178 / 454) {
            hw = _h * 178 / 454;
        }
        _hits.add([i, 0, y0, _w, y0 + h]);
        dc.setColor(fill, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(_cx - hw, y0, 2 * hw, h, rad);
        if (i == _focus) {
            dc.setColor(color, Graphics.COLOR_TRANSPARENT);
            dc.setPenWidth(3);
            dc.drawRoundedRectangle(_cx - hw, y0, 2 * hw, h, rad);
            dc.setPenWidth(1);
        }
        return hw;
    }

    // The event on now: its name, when it ends, how long is left, and a bar of how much of it
    // has passed. With none on, the next one, and in how long it starts. Two at once: pair().
    private function eventCard(y0 as Number, h as Number) as Void {
        var dc = _dc as Dc;
        var k = _h;
        var hw = card(0, y0, h, k * 26 / 454, _on ? Palette.CARD_NOW : Palette.CARD, _on ? Ui.NOW : Ui.ACCENT);
        var pad = k * 16 / 454;
        var tw = 2 * (hw - pad);
        var tr = _cx + hw - pad;
        if (_top.size() == 0) {
            nothing(y0 + h / 2, hw);
            return;
        }
        if (_top.size() > 1) {
            pair(y0, h, tr, tw);
            return;
        }
        var e = event(0);
        var bar = _on && part(0) < 1 ? k * 24 / 454 : 0; // the bar, and the space over it

        // The name: large if it fits on a line, else small, on two lines if there is room.
        var row = dc.getFontHeight(Ui.fs) * 37 / 45;
        var name = e[2] as String;
        var lines = [] as Array<String>;
        var font = Ui.fl;
        var nh = dc.getFontHeight(Ui.fl) * 46 / 59;
        if (Rtl.split(dc, name, Ui.fl, tw, 2).size() <= 1) {
            lines.add(Rtl.fit(dc, name, Ui.fl, tw));
        } else {
            font = Ui.fs;
            nh = row;
            lines = Rtl.few(dc, name, Ui.fs, tw, 4 * row + bar <= h ? 2 : 1);
        }
        var yy = y0 + (h - bar - lines.size() * nh - 2 * row) / 2;
        for (var j = 0; j < lines.size(); j++) {
            text(tr, yy + nh / 2, font, lines[j], Graphics.COLOR_WHITE, R);
            yy += nh;
        }
        text(tr, yy + row / 2, Ui.fs, Rtl.fit(dc, Schedule.when(dc, e, _on, tw), Ui.fs, tw), Graphics.COLOR_LT_GRAY, R);
        yy += row;
        text(tr, yy + row / 2, Ui.fs, Schedule.leftIn(dc, e, _now, tw), _on ? Ui.NOW : Ui.ACCENT, R);
        if (bar > 0) {
            progress(tr, y0 + h - k * 24 / 454, tw, k * 8 / 454, 1 - part(0));
        }
    }

    // Two events at once, one over the other: the name of each, and under it when it ends (at
    // the right) and how long is left (at the left); for two that start together, when they
    // start and in how long.
    private function pair(y0 as Number, h as Number, tr as Number, tw as Number) as Void {
        var dc = _dc as Dc;
        var pad = _h * 6 / 454;
        var row = (h - 4 * pad) / 4;
        for (var i = 0; i < 2; i++) {
            var e = event(i);
            var yy = y0 + pad + i * (h / 2 - pad / 2) + row / 2 + pad / 2;
            var w = tw;
            if (i == 1) {
                dc.setColor(_on ? Palette.TRACK : Palette.DIM, Graphics.COLOR_TRANSPARENT);
                dc.fillRectangle(tr - tw, y0 + h / 2 - 1, tw, 2);
                var plus = more();
                if (plus.length() > 0) {
                    w -= dc.getTextWidthInPixels(plus, Ui.fs) + pad;
                    text(tr - tw, yy, Ui.fs, plus, Ui.ACCENT, L);
                }
            }
            text(tr, yy, Ui.fs, Rtl.fit(dc, e[2] as String, Ui.fs, w), Graphics.COLOR_WHITE, R);
            yy += row;
            sides(e, tr, tw, yy, 2 * pad);
        }
    }

    // On one line, `w` wide: when an event ends at the right, and how long is left at the left
    // (before it starts: when it does, and in how long).
    private function sides(e as Array, tr as Number, w as Number, yy as Number, gap as Number) as Void {
        var dc = _dc as Dc;
        var n = left(e);
        var a = _on ? (n >= 0 ? Schedule.times(["", e[1]]) : "עכשיו") : e[0] as String;
        var b = n >= 0 ? leftText(e) : "";
        // Without "עד" or "בעוד" where the two would touch: the font is as large on a small screen.
        if (dc.getTextWidthInPixels(Rtl.unglue(a + b), Ui.fs) + gap > w) {
            if (!_on) {
                b = Ui.span(n);
            } else if (n >= 0) {
                a = e[1] as String;
            }
        }
        text(tr, yy, Ui.fs, Rtl.fit(dc, a, Ui.fs, w), Graphics.COLOR_LT_GRAY, R);
        text(tr - w, yy, Ui.fs, Rtl.fit(dc, b, Ui.fs, w), _on ? Ui.NOW : Ui.ACCENT, L);
    }

    // The icon at the right (where Hebrew starts), then the name; the count at the left.
    private function tile(i as Number, y0 as Number, th as Number, name as String, n as Number) as Void {
        var dc = _dc as Dc;
        var hw = card(i, y0, th, th / 3, i == _focus ? Palette.CARD_FOCUS : Palette.CARD, Ui.ACCENT);
        var iy = y0 + th / 2;
        var ix = _cx + hw - th * 6 / 10;
        Ui.icon(dc, i, ix, iy, th * 26 / 100, Ui.ACCENT);
        if (n > 0) {
            Ui.badge(dc, _cx - hw + th * 6 / 10, iy, th * 30 / 100, n, Ui.ACCENT);
        }
        var tr = ix - th * 6 / 10;
        text(tr, iy, Ui.fl, Rtl.fit(dc, name, Ui.fl, tr - (_cx - hw + th)), Graphics.COLOR_WHITE, R);
    }
}
