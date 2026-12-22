// The day as blocks on an hour scale, in their kinds' colours, with a red line at now.
// Swipe or UP/DOWN: an hour earlier or later. A tap or START: today or tomorrow.
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.WatchUi;

class TimelineView extends WatchUi.View {
    const SPAN = 240;              // minutes on the screen
    private var _start as Number;  // the first minute shown
    private var _today as Boolean = true;

    function initialize() {
        View.initialize();
        _start = aroundNow();
    }

    private function aroundNow() as Number {
        var now = Store.nowMinutes();
        var s = now - now % 30 - 60;
        if (s > 24 * 60 - SPAN) {
            s = 24 * 60 - SPAN;   // late in the evening: the scale ends at midnight
        }
        return s < 0 ? 0 : s;
    }

    private function events() as Array {
        return Store.list(Ui.summary(), _today ? "ev" : "ev2");
    }

    // The font, and a title cut to its block: NativeTimeline has the watch's own.
    protected function font() as FontType {
        return Ui.fs as FontType;
    }

    protected function text(dc as Dc, s as String, width as Number, height as Number) as String {
        return Ui.fit(dc, s, Ui.fs, width);
    }

    function scroll(mins as Number) as Void {
        _start += mins;
        if (_start > 24 * 60 - SPAN) {
            _start = 24 * 60 - SPAN;
        }
        if (_start < 0) {
            _start = 0;
        }
        WatchUi.requestUpdate();
    }

    function toggleDay() as Void {
        _today = !_today;
        _start = aroundNow();
        if (!_today) {
            var ev = events();
            for (var i = 0; i < ev.size(); i++) {
                var s = Store.minutes((ev[i] as Array)[0]);
                if (s >= 0) {
                    _start = s - s % 30 - 30;
                    break;
                }
            }
        }
        scroll(0);
    }

    function onUpdate(dc as Dc) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var c = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        var f = font();

        var top = h * 16 / 100;
        var bottom = h * 88 / 100;
        var ppm = (bottom - top).toFloat() / SPAN;
        var xHours = w * 19 / 100;
        var x0 = w * 28 / 100;
        var x1 = w * 84 / 100;

        dc.setColor(Ui.ACCENT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(w / 2, h * 8 / 100, f, text(dc, _today ? "היום" : "מחר", w / 2, h / 6), c);

        // The hours.
        for (var m = _start - _start % 60 + 60; m < _start + SPAN; m += 60) {
            var y = top + ((m - _start) * ppm).toNumber();
            dc.setColor(0x2A2A2A, Graphics.COLOR_TRANSPARENT);
            dc.drawLine(x0, y, x1, y);
            dc.setColor(Graphics.COLOR_DK_GRAY, Graphics.COLOR_TRANSPARENT);
            dc.drawText(xHours, y, f, (m / 60).format("%02d") + ":00", c);
        }

        // The events. Two that overlap share the width.
        var ev = events();
        var colEnd = [-1, -1];
        var lineH = dc.getFontHeight(f);
        for (var i = 0; i < ev.size(); i++) {
            var e = ev[i] as Array;
            var s = Store.minutes(e[0]);
            if (s < 0) {
                continue;
            }
            var en = Store.minutes(e[1]);
            if (en <= s) {
                en = s + 30;
            }
            var col = s >= (colEnd[0] as Number) ? 0 : 1;
            colEnd[col] = en;
            if (en <= _start || s >= _start + SPAN) {
                continue;
            }
            var nextStart = i + 1 < ev.size() ? Store.minutes((ev[i + 1] as Array)[0]) : -1;
            var shared = col == 1 || (nextStart >= 0 && nextStart < en);
            var y0 = top + (((s > _start ? s : _start) - _start) * ppm).toNumber();
            var y1 = top + (((en < _start + SPAN ? en : _start + SPAN) - _start) * ppm).toNumber();
            var half = (x1 - x0) / 2;
            // Hebrew reads from the right, so the first of two shares the right half.
            var bx = shared ? (col == 0 ? x0 + half + 1 : x0) : x0;
            var bw = shared ? half - 1 : x1 - x0;
            var bh = y1 - y0 - 2 > 3 ? y1 - y0 - 2 : 3;
            dc.setColor(Ui.kindColor(e), Graphics.COLOR_TRANSPARENT);
            dc.fillRoundedRectangle(bx, y0 + 1, bw, bh, 4);
            if (bh >= lineH) {
                dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
                dc.drawText(bx + bw - 6, y0 + 1 + bh / 2, f, text(dc, e[2] as String, bw - 12, bh),
                    Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER);
            }
        }

        // Now.
        var now = Store.nowMinutes();
        if (_today && now >= _start && now <= _start + SPAN) {
            var y = top + ((now - _start) * ppm).toNumber();
            dc.setColor(0xFF3B3B, Graphics.COLOR_TRANSPARENT);
            dc.setPenWidth(3);
            dc.drawLine(x0 - 6, y, x1 + 4, y);
            dc.fillCircle(x0 - 6, y, 5);
            dc.setPenWidth(1);
        }
        if (ev.size() == 0) {
            dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
            dc.drawText(w / 2, h / 2, f, text(dc, _today ? "אין אירועים היום" : "אין עדיין לו\"ז למחר", x1 - x0, h / 3), c);
        }
    }
}

class TimelineDelegate extends WatchUi.BehaviorDelegate {
    private var _view as TimelineView;

    function initialize(view as TimelineView) {
        BehaviorDelegate.initialize();
        _view = view;
    }

    function onNextPage() as Boolean {
        _view.scroll(60);
        return true;
    }

    function onPreviousPage() as Boolean {
        _view.scroll(-60);
        return true;
    }

    // Not handled here, so that a tap comes to onTap and START to onKey (see CLAUDE.md).
    function onSelect() as Boolean {
        return false;
    }

    function onTap(evt as WatchUi.ClickEvent) as Boolean {
        _view.toggleDay();
        return true;
    }

    function onKey(evt as WatchUi.KeyEvent) as Boolean {
        if (evt.getKey() == WatchUi.KEY_ENTER) {
            _view.toggleDay();
            return true;
        }
        return false;
    }
}
