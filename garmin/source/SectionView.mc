// One section of the summary, as cards in a scrolling column: 0 today's events (a time
// chip each, the one on now in green), 1 what is open (a card per kind with its count),
// 2 recent messages (three lines each; a tap opens one in full).
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.WatchUi;

class SectionView extends WatchUi.View {
    // Sizes below are for the text font of the big watches (HebS, 45 px high) and scale with
    // the one in use (the 240 px watches have a smaller one): see px().
    private const TIME_W = 96;   // the chip column at the right of a card, for a time
    private const COUNT_W = 58;  // and for a count
    private var _fh = 45;        // the text font's height
    private var _lh = 59;        // the title font's

    private var _sec as Number;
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
    private var _offset = 0;
    private var _top = 56;       // drawn only inside this band, which the round screen
    private var _bottom = 398;   // shows whole at the column's width

    function initialize(sec as Number) {
        View.initialize();
        _sec = sec;
        var ds = System.getDeviceSettings();
        var sw = ds.screenWidth;
        // A rectangle (the Venu Sq 2) is as wide at the top as in the middle: the cards can
        // take all of it but the margins and the scroll arc.
        _column = ds.screenShape == System.SCREEN_SHAPE_RECTANGLE ? sw * 17 / 20 : sw * 300 / 454;
        _pad = sw * 14 / 454;
    }

    // ---------- input ----------

    function scroll(dir as Number) as Void {
        var band = _bottom - _top;
        _offset += dir * band * 2 / 3;
        clamp();
        WatchUi.requestUpdate();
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
        var top = 0;
        for (var i = 0; i < _rows.size(); i++) {
            var h = ((_rows as Array)[i] as Array)[4] as Number;
            if (at >= top && at < top + h) {
                row = i;
                break;
            }
            top += h;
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
        var tops = [0] as Array<Number>;
        for (var i = 0; i < _rows.size(); i++) {
            tops.add(tops[i] + (((_rows as Array)[i] as Array)[4] as Number));
        }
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
        _bottom = System.getDeviceSettings().screenShape == System.SCREEN_SHAPE_RECTANGLE
            ? size - size * 16 / 454 : size - _top;
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        if (_rows == null || _ver != Ui.version) {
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

        // Row tops, then the cards behind the rows.
        var ys = new [_rows.size() + 1] as Array<Number>;
        ys[0] = _top - _offset;
        for (var i = 0; i < _rows.size(); i++) {
            ys[i + 1] = ys[i] + (((_rows as Array)[i] as Array)[4] as Number);
        }
        for (var i = 0; i < _cards.size(); i++) {
            var c = (_cards as Array)[i] as Array;
            var a = ys[c[0] as Number];
            var b = ys[c[1] as Number];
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
            var r = (_rows as Array)[i] as Array;
            var y = ys[i];
            var h = r[4] as Number;
            if (y + h <= _top || y >= _bottom || (r[0] as String).length() == 0) {
                continue;
            }
            var mid = y + h / 2;
            if (r[6] != null) {
                // The chip: a time or a count, on a rounded pill at the card's right.
                var cw = dc.getTextWidthInPixels(r[6] as String, Ui.fs) + px(20);
                if (cw > px(TIME_W - 8)) {
                    cw = px(TIME_W - 8);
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
        var sum = Store.summary();
        var titles = ["היום", "לטיפול", "הודעות"];
        var title = titles[_sec] as String;
        if (_sec == 0 && sum != null && !Store.today().equals(sum.get("day"))) {
            title = "לו\"ז (לא עדכני)";
        }
        add(dc, title, Ui.fl, Ui.ACCENT, Graphics.TEXT_JUSTIFY_CENTER, 0);
        space(8);
        if (sum != null) {
            if (_sec == 0) {
                today(dc, sum);
            } else if (_sec == 1) {
                open(dc, sum);
            } else {
                messages(dc, sum);
            }
        }
        space(40);
        _height = 0;
        for (var i = 0; i < _rows.size(); i++) {
            _height += ((_rows as Array)[i] as Array)[4] as Number;
        }
    }

    private function today(dc as Dc, sum as Dictionary) as Void {
        var ev = Store.list(sum, "ev");
        var live = Store.today().equals(sum.get("day"));
        if (ev.size() == 0) {
            add(dc, "אין אירועים היום", Ui.fs, Graphics.COLOR_LT_GRAY, Graphics.TEXT_JUSTIFY_CENTER, 0);
            return;
        }
        var now = Store.nowMinutes();
        // What is over folds into one line: the screen opens on now and next.
        var done = 0;
        if (live) {
            for (var i = 0; i < ev.size(); i++) {
                if (Store.isOver(ev[i] as Array, now)) {
                    done++;
                }
            }
        }
        if (done > 0) {
            var text = done == ev.size() ? "כל האירועים הסתיימו" : (done == 1 ? "אירוע אחד הסתיים" : "הסתיימו " + done + " אירועים");
            add(dc, text, Ui.fs, Graphics.COLOR_DK_GRAY, Graphics.TEXT_JUSTIFY_CENTER, 0);
            space(8);
        }
        var wide = _column - 2 * _pad - px(TIME_W);
        for (var i = 0; i < ev.size(); i++) {
            var e = ev[i] as Array;
            if (live && Store.isOver(e, now)) {
                continue;
            }
            var start = Store.minutes(e[0]);
            var end = Store.minutes(e[1]);
            var isNow = live && start >= 0 && start <= now && (end < 0 || now < end);
            var first = _rows.size();
            space(10);
            var lines = Rtl.wrap(dc, e[2] as String, Ui.fs, wide);
            for (var j = 0; j < lines.size(); j++) {
                _rows.add([lines[j], Ui.fs, Graphics.COLOR_WHITE, Graphics.TEXT_JUSTIFY_RIGHT, px(38), px(TIME_W),
                    j == 0 ? e[0] : null, isNow ? Ui.NOW : Palette.CHIP, isNow ? Graphics.COLOR_BLACK : Graphics.COLOR_WHITE]);
            }
            // A no-break space (U+00A0) keeps "עד" with its time.
            var nb = (0xA0 as Number).toChar().toString();
            var more = (e[1] as String).length() > 0 ? "עד" + nb + e[1] : "";
            if (isNow) {
                more = more.length() > 0 ? "עכשיו " + more : "עכשיו";
            }
            if (e.size() > 3 && e[3] instanceof String && (e[3] as String).length() > 0) {
                more += (more.length() > 0 ? " · " : "") + e[3];
            }
            // Under the title, across the whole card (only the title's first line has a chip).
            if (more.length() > 0) {
                var sub = Rtl.wrap(dc, more, Ui.fs, _column - 2 * _pad);
                for (var j = 0; j < sub.size(); j++) {
                    _rows.add([sub[j], Ui.fs, isNow ? Ui.NOW : Graphics.COLOR_LT_GRAY, Graphics.TEXT_JUSTIFY_RIGHT, px(34), 0, null, 0, 0]);
                }
            }
            space(10);
            _cards.add([first, _rows.size(), isNow ? Palette.CARD_NOW : Palette.CARD, e.size() > 4 ? Ui.kindColor(e) : null]);
            space(10);
        }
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
                    j == 0 ? n.toString() : null, Ui.ACCENT, Graphics.COLOR_BLACK]);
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

    function initialize(view as SectionView, main as MainView) {
        BehaviorDelegate.initialize();
        _view = view;
        _main = main;
    }

    function onNextPage() as Boolean {
        _view.scroll(1);
        return true;
    }

    function onPreviousPage() as Boolean {
        _view.scroll(-1);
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
        HebMenu.settings(_main, 1);
        return true;
    }
}
