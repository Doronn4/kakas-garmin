// Cards in a scrolling column: 0 one event in full (from the schedule, ScheduleView), 1 what
// is open (a card per kind with its count), 2 recent messages (three lines each; a tap opens
// one in full).
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

class SectionView extends WatchUi.View {
    // Sizes below are for the text font of the big watches (HebS, 45 px high) and scale with
    // the one in use (the 240 px watches have a smaller one): see px().
    private const COUNT_W = 58;  // the chip column at the right of a card, for a count
    private var _fh = 45;        // the text font's height
    private var _lh = 59;        // the title font's

    private var _sec as Number;
    private var _event;          // the event of section 0
    private var _day = null;     // its day, if that is not the summary's: the title
    private var _today = false;  // and if that day is today
    private var _minute = -1;    // the one its time left is from
    private var _column = 300;   // card width, centred on the round screen (454 px)
    private var _pad = 14;       // text inset inside a card
    // Rows: [text in display order, font, colour, justification, height, inset from the
    // text's right edge, chip text or null, chip fill, chip text colour].
    private var _rows = null;
    private var _cards = [];     // [first row, end row, fill, a stripe colour or null]
    private var _hits = [];      // [first row, end row, message index] for taps
    private var _open = {};      // messages opened in full, by index
    private var _ver = -1;
    private var _height = 0;
    private var _tops as Array<Number> = [] as Array<Number>;    // each row's top in the column, and the end
    private var _offset = 0;
    private var _goal = 0;       // where a scroll is on its way to
    private var _glide = null;   // the timer that takes it there
    private var _dragY = 0;      // the finger's last place, when it was there, and its speed
    private var _dragAt = 0;
    private var _speed = 0.0;    // pixels a millisecond
    private var _top = 56;       // drawn only inside this band, which the round screen
    private var _bottom = 398;   // shows whole at the column's width

    function initialize(sec as Number, event as Array?) {
        View.initialize();
        _sec = sec;
        _event = event;
        var sw = Ui.width;
        // A rectangle (the Venu Sq 2) is as wide at the top as in the middle: the cards can
        // take all of it but the margins and the scroll arc.
        _column = Ui.rect ? sw * 17 / 20 : sw * 300 / 454;
        _pad = sw * 14 / 454;
    }

    // Section 0 for an event of another day (the timeline's).
    function ofDay(name as String, today as Boolean) as Void {
        _day = name;
        _today = today;
    }

    // ---------- input ----------

    // A page up or down, from a button or a swipe. A swipe that already moved the column with
    // the finger (drag) glided on when it was let go: that is all of it.
    function scroll(dir as Number) as Void {
        if (_dragAt > 0 && System.getTimer() - _dragAt < 600) {
            return;
        }
        glideTo((_glide != null ? _goal : _offset) + dir * (_bottom - _top) * 2 / 3);
    }

    private function glideTo(to as Number) as Void {
        var max = _height - (_bottom - _top);
        _goal = to > max ? max : to;
        if (_goal < 0) {
            _goal = 0;
        }
        if (!Palette.SMOOTH) {      // the older watches redraw too slowly for it
            _offset = _goal;
            WatchUi.requestUpdate();
        } else if (_glide == null && _goal != _offset) {
            _glide = new Timer.Timer();
            (_glide as Timer.Timer).start(method(:step), 50, true);
            step();
        }
    }

    // Public for the timer: most of the way first, then slower.
    function step() as Void {
        var d = _goal - _offset;
        if (d.abs() < 4) {
            _offset = _goal;
            still();
        } else {
            _offset += d * 2 / 5 + (d > 0 ? 1 : -1);
        }
        WatchUi.requestUpdate();
    }

    private function still() as Void {
        if (_glide != null) {
            (_glide as Timer.Timer).stop();
            _glide = null;
        }
    }

    function onHide() as Void {
        still();
    }

    // The column follows the finger, and glides on when it is let go.
    function drag(start as Boolean, stop as Boolean, y as Number) as Void {
        var now = System.getTimer();
        if (start) {
            still();
            _speed = 0.0;
        } else {
            var d = _dragY - y;
            var ms = now - _dragAt;
            if (d != 0) {
                _speed = d.toFloat() / (ms > 10 ? ms : 10);
                _offset += d;
                clamp();
                WatchUi.requestUpdate();
            } else if (ms > 80) {
                _speed = 0.0;       // it rested before it was let go
            }
            if (stop && _speed.abs() > 0.15) {
                glideTo(_offset + (_speed * 260).toNumber());
            }
        }
        _dragY = y;
        _dragAt = now;
    }

    private function clamp() as Void {
        var max = _height - (_bottom - _top);
        if (_offset > max) {
            _offset = max;
        }
        if (_offset < 0) {
            _offset = 0;
        }
    }

    // A tap on a cut message opens it in full (and closes it again).
    function tap(y as Number) as Boolean {
        if (_rows == null) {
            return false;
        }
        var at = y - _top + _offset;
        var row = -1;
        for (var i = 0; i < _rows.size(); i++) {
            if (at >= _tops[i] && at < _tops[i + 1]) {
                row = i;
                break;
            }
        }
        for (var i = 0; i < _hits.size(); i++) {
            var hit = (_hits as Array)[i] as Array;
            if (row >= (hit[0] as Number) && row < (hit[1] as Number)) {
                toggle(hit[2] as Number);
                return true;
            }
        }
        return false;
    }

    // START on a watch with no touchscreen (the older Forerunners): opens, or closes, the
    // first message on the screen that is cut.
    function press() as Boolean {
        if (_rows == null || _hits.size() == 0) {
            return false;
        }
        var tops = _tops;
        var band = _bottom - _top;
        for (var i = 0; i < _hits.size(); i++) {
            var hit = (_hits as Array)[i] as Array;
            if (tops[hit[1] as Number] > _offset && tops[hit[0] as Number] < _offset + band) {
                toggle(hit[2] as Number);
                return true;
            }
        }
        return false;
    }

    private function toggle(k as Number) as Void {
        if (_open.hasKey(k)) {
            _open.remove(k);
        } else {
            _open.put(k, true);
        }
        _rows = null;
        WatchUi.requestUpdate();
    }

    // ---------- drawing ----------

    function onUpdate(dc as Dc) as Void {
        var size = dc.getHeight();
        _top = size * 56 / 454;
        _bottom = Ui.rect
            ? size - size * 16 / 454 : size - _top;
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        Ui.smooth(dc);
        var minute = Store.nowMinutes();
        if (_rows == null || _ver != Ui.version || (_sec == 0 && minute != _minute)) {
            _minute = minute;
            if (_ver != Ui.version) {
                _open = {};
            }
            _ver = Ui.version;
            build(dc);
        }
        clamp();
        var w = dc.getWidth();
        var cx = w / 2;
        var x0 = cx - _column / 2;
        var right = cx + _column / 2 - _pad;
        dc.setClip(0, _top, w, _bottom - _top);

        // The cards, then the rows over them; only what is on the screen.
        var from = _top - _offset;
        for (var i = 0; i < _cards.size(); i++) {
            var c = (_cards as Array)[i] as Array;
            var a = from + _tops[c[0] as Number];
            var b = from + _tops[c[1] as Number];
            if (b > _top && a < _bottom) {
                dc.setColor(c[2] as Number, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(x0, a, _column, b - a, px(18));
                if (c.size() > 3 && c[3] != null) {
                    // An event's kind, as a stripe at the card's right edge.
                    dc.setColor(c[3] as Number, Graphics.COLOR_TRANSPARENT);
                    dc.fillRoundedRectangle(x0 + _column - _pad * 6 / 10, a + px(14), _pad * 4 / 10, b - a - 2 * px(14), 3);
                }
            }
        }
        for (var i = 0; i < _rows.size(); i++) {
            var y = from + _tops[i];
            if (y >= _bottom) {
                break;
            }
            var r = (_rows as Array)[i] as Array;
            var h = r[4] as Number;
            if (y + h <= _top || (r[0] as String).length() == 0) {
                continue;
            }
            var mid = y + h / 2;
            if (r[6] != null) {
                // The chip: a count, on a rounded pill at the card's right.
                var cw = dc.getTextWidthInPixels(r[6] as String, Ui.fs) + px(20);
                if (cw > px(88)) {
                    cw = px(88);
                }
                dc.setColor(r[7] as Number, Graphics.COLOR_TRANSPARENT);
                dc.fillRoundedRectangle(right - cw, mid - px(17), cw, px(34), px(17));
                dc.setColor(r[8] as Number, Graphics.COLOR_TRANSPARENT);
                dc.drawText(right - cw / 2, mid, Ui.fs, r[6] as String, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            }
            dc.setColor(r[2] as Number, Graphics.COLOR_TRANSPARENT);
            if (r[3] == Graphics.TEXT_JUSTIFY_CENTER) {
                dc.drawText(cx, mid, r[1], r[0] as String, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            } else {
                dc.drawText(right - (r[5] as Number), mid, r[1], r[0] as String, Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER);
            }
        }
        dc.clearClip();
        drawScrollbar(dc, _bottom - _top);
    }

    // Where the page is, as an arc along the right edge of the round screen.
    private function drawScrollbar(dc as Dc, band as Number) as Void {
        if (_height <= band) {
            return;
        }
        var cx = dc.getWidth() / 2;
        var cy = dc.getHeight() / 2;
        var r = cx - 7;
        var span = 50;                                   // degrees, centred on 3 o'clock
        var thumb = span * band / _height;
        if (thumb < 8) {
            thumb = 8;
        }
        var top = span / 2 - (span - thumb) * _offset / (_height - band);
        dc.setPenWidth(5);
        dc.setColor(0x555555, Graphics.COLOR_TRANSPARENT);
        dc.drawArc(cx, cy, r, Graphics.ARC_COUNTER_CLOCKWISE, 360 - span / 2, span / 2);
        dc.setColor(Ui.ACCENT, Graphics.COLOR_TRANSPARENT);
        dc.drawArc(cx, cy, r, Graphics.ARC_COUNTER_CLOCKWISE, (top - thumb + 360) % 360, (top + 360) % 360);
        dc.setPenWidth(1);
    }

    // ---------- the rows ----------

    private function build(dc as Dc) as Void {
        _rows = [];
        _cards = [];
        _hits = [];
        _fh = dc.getFontHeight(Ui.fs);
        _lh = dc.getFontHeight(Ui.fl);
        var sum = Saved.summary();
        var titles = ["אירוע", "לטיפול", "הודעות"];
        add(dc, _day != null ? _day as String : titles[_sec] as String, Ui.fl, Ui.ACCENT, Graphics.TEXT_JUSTIFY_CENTER, 0);
        space(8);
        if (_sec == 0) {
            event(dc, _event as Array);
        } else if (sum != null) {
            if (_sec == 1) {
                open(dc, sum);
            } else {
                messages(dc, sum);
            }
        }
        space(40);
        _height = 0;
        _tops = [0] as Array<Number>;
        for (var i = 0; i < _rows.size(); i++) {
            _height += ((_rows as Array)[i] as Array)[4] as Number;
            _tops.add(_height);
        }
    }

    // The whole name, the times, how long is left (or until it starts) and the place.
    private function event(dc as Dc, e as Array) as Void {
        var now = Store.nowMinutes();
        var live = _day != null ? _today : Ui.live();
        var on = live && Store.isNow(e, now);
        var right = Graphics.TEXT_JUSTIFY_RIGHT;
        var first = _rows.size();
        space(10);
        add(dc, e[2] as String, large(dc, e[2] as String) ? Ui.fl : Ui.fs, Graphics.COLOR_WHITE, right, 0);
        var times = Schedule.times(e);
        if (times.length() > 0) {
            add(dc, times, Ui.fs, Graphics.COLOR_LT_GRAY, right, 0);
        }
        var left = !live ? "" : (Store.isOver(e, now) ? "הסתיים" : Schedule.left(e, now));
        if (left.length() > 0) {
            add(dc, left, Ui.fs, on ? Ui.NOW : Ui.ACCENT, right, 0);
        }
        var place = Schedule.place(e);
        if (place.length() > 0) {
            add(dc, place, Ui.fs, Graphics.COLOR_LT_GRAY, right, 0);
        }
        space(10);
        _cards.add([first, _rows.size(), on ? Palette.CARD_NOW : Palette.CARD, e.size() > 4 ? Ui.kindColor(e) : null]);
    }

    // Does a name fit in the large font: on three lines at most, and no word cut?
    private function large(dc as Dc, name as String) as Boolean {
        var wide = _column - 2 * _pad;
        var words = Rtl.words(name);
        for (var i = 0; i < words.size(); i++) {
            if (dc.getTextWidthInPixels(words[i], Ui.fl) > wide) {
                return false;
            }
        }
        return Rtl.split(dc, name, Ui.fl, wide, 4).size() <= 3;
    }

    private function open(dc as Dc, sum as Dictionary) as Void {
        var kinds = [
            ["פניות שלא נקראו", "inq", null],
            ["משימות לוגיסטיקה", "lt", "ltl"],
            ["משימות להגשה", "dt", "dtl"],
            ["משובים למילוי", "mb", "mbl"],
            ["סקרים פתוחים", "pl", "pll"],
            ["טפסים למילוי", "fm", "fml"]
        ];
        var wide = _column - 2 * _pad;
        var any = false;
        for (var i = 0; i < kinds.size(); i++) {
            var kd = kinds[i] as Array;
            var n = Store.num(sum, kd[1] as String);
            if (n == 0) {
                continue;
            }
            any = true;
            var first = _rows.size();
            space(10);
            var head = Rtl.wrap(dc, kd[0] as String, Ui.fs, wide - px(COUNT_W));
            for (var j = 0; j < head.size(); j++) {
                _rows.add([head[j], Ui.fs, Graphics.COLOR_WHITE, Graphics.TEXT_JUSTIFY_RIGHT, px(40), px(COUNT_W),
                    j == 0 ? (n > 99 ? "99" : n.toString()) : null, Ui.ACCENT, Graphics.COLOR_BLACK]);
            }
            if (kd[2] != null) {
                var items = Store.list(sum, kd[2] as String);
                for (var j = 0; j < items.size(); j++) {
                    var it = items[j];
                    var text = it instanceof Array ? join(it as Array) : it.toString();
                    add(dc, "• " + text, Ui.fs, Graphics.COLOR_LT_GRAY, Graphics.TEXT_JUSTIFY_RIGHT, 0);
                }
            }
            space(10);
            _cards.add([first, _rows.size(), Palette.CARD]);
            space(10);
        }
        if (!any) {
            space(20);
            add(dc, "אין משהו פתוח", Ui.fs, Graphics.COLOR_LT_GRAY, Graphics.TEXT_JUSTIFY_CENTER, 0);
        }
    }

    private function messages(dc as Dc, sum as Dictionary) as Void {
        var msgs = Store.list(sum, "msg");
        if (msgs.size() == 0) {
            space(20);
            add(dc, "אין הודעות", Ui.fs, Graphics.COLOR_LT_GRAY, Graphics.TEXT_JUSTIFY_CENTER, 0);
            return;
        }
        var wide = _column - 2 * _pad;
        var right = Graphics.TEXT_JUSTIFY_RIGHT;
        var touch = System.getDeviceSettings().isTouchScreen;
        for (var i = 0; i < msgs.size(); i++) {
            var m = msgs[i] as Array;
            var first = _rows.size();
            space(10);
            if (m[0] instanceof String && (m[0] as String).length() > 0) {
                add(dc, m[0] as String, Ui.fs, Ui.ACCENT, right, 0);
            }
            var body = m[1] as String;
            var opened = _open.hasKey(i);
            var lines = Rtl.split(dc, body, Ui.fs, wide, opened ? 0 : 4);
            if (lines.size() <= 3 || opened) {
                add(dc, body, Ui.fs, Graphics.COLOR_WHITE, right, 0);
                if (lines.size() > 3) {
                    add(dc, touch ? "הקישו לסגירה" : "START לסגירה", Ui.fs, Graphics.COLOR_DK_GRAY, right, 0);
                }
            } else {
                var heb = Rtl.hasHeb(body);
                for (var j = 0; j < 2; j++) {
                    _rows.add([heb ? Rtl.line(lines[j]) : lines[j], Ui.fs, Graphics.COLOR_WHITE, right, px(38), 0, null, 0, 0]);
                }
                // The third line ends in "…": there is more (a fourth line at least).
                _rows.add([Rtl.cut(dc, lines[2] + " " + lines[3], Ui.fs, wide), Ui.fs, Graphics.COLOR_WHITE, right, px(38), 0, null, 0, 0]);
                add(dc, touch ? "הקישו להמשך" : "START להמשך", Ui.fs, Graphics.COLOR_DK_GRAY, right, 0);
            }
            space(10);
            if (lines.size() > 3) {
                _hits.add([first, _rows.size(), i]);
            }
            _cards.add([first, _rows.size(), Palette.CARD]);
            space(10);
        }
    }

    private function join(parts as Array) as String {
        var s = "";
        for (var i = 0; i < parts.size(); i++) {
            if (parts[i] instanceof String && (parts[i] as String).length() > 0) {
                s += (s.length() > 0 ? " " : "") + parts[i];
            }
        }
        return s;
    }

    // `text` wrapped to the card's width (less `inset`), one row per line.
    private function add(dc as Dc, text as String, font, color as Number, just as Number, inset as Number) as Void {
        var h = font == Ui.fl ? 52 * _lh / 59 : px(38);
        var lines = Rtl.wrap(dc, text, font, _column - 2 * _pad - inset);
        for (var i = 0; i < lines.size(); i++) {
            _rows.add([lines[i], font, color, just, h, inset, null, 0, 0]);
        }
    }

    private function space(h as Number) as Void {
        _rows.add(["", Ui.fs, Graphics.COLOR_BLACK, Graphics.TEXT_JUSTIFY_CENTER, px(h), 0, null, 0, 0]);
    }

    // A size laid out for the big watches' text font, for the font in use.
    private function px(n as Number) as Number {
        return n * _fh / 45;
    }
}

class SectionDelegate extends WatchUi.BehaviorDelegate {
    private var _view as SectionView;
    private var _main as MainView;
    private var _depth as Number;    // screens over the home screen, this one included

    function initialize(view as SectionView, main as MainView, depth as Number) {
        BehaviorDelegate.initialize();
        _view = view;
        _main = main;
        _depth = depth;
    }

    function onNextPage() as Boolean {
        _view.scroll(1);
        return true;
    }

    function onPreviousPage() as Boolean {
        _view.scroll(-1);
        return true;
    }

    // Connect IQ 3.3 and up; the older watches have no touchscreen anyway.
    (:fullcolor)
    function onDrag(evt as WatchUi.DragEvent) as Boolean {
        var t = evt.getType();
        _view.drag(t == WatchUi.DRAG_TYPE_START, t == WatchUi.DRAG_TYPE_STOP, evt.getCoordinates()[1]);
        return true;
    }

    // Not handled here, so that a tap comes to onTap and START to onKey.
    function onSelect() as Boolean {
        return false;
    }

    function onTap(evt as WatchUi.ClickEvent) as Boolean {
        _view.tap(evt.getCoordinates()[1]);
        return true;
    }

    function onKey(evt as WatchUi.KeyEvent) as Boolean {
        if (evt.getKey() == WatchUi.KEY_ENTER) {
            if (System.getDeviceSettings().isTouchScreen || !_view.press()) {
                _main.refresh();
            }
            return true;
        }
        return false;
    }

    function onMenu() as Boolean {
        HebMenu.settings(_main, _depth);
        return true;
    }
}
