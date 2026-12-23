// The day on an hour scale: a dark card for each event, as tall as it is long, with a stripe in its
// kind's colour, its name and its hours, and a red line at now. Events at the same time share the
// width. It follows the finger; UP/DOWN: an hour earlier or later. A tap or START: today or tomorrow.
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

// An event with its place. The text is worked out when it is first drawn: a whole day's at once is
// too slow for the Venu 2.
class TimelineBlock {
    var event as Array;
    var from as Number;             // minutes of the day
    var to as Number;
    var col as Number = 0;          // its column, of `cols`, from the right
    var cols as Number = 1;
    var lines as Array<String>? = null;
    var hours as String = "";

    function initialize(e as Array, s as Number, en as Number) {
        event = e;
        from = s;
        to = en;
    }
}

class TimelineView extends WatchUi.View {
    private const RED = 0xFF5A4F;

    private var _today as Boolean = true;
    private var _blocks as Array<TimelineBlock> = [] as Array<TimelineBlock>;
    private var _version = -1;      // Ui.version the blocks are from
    private var _ppm as Float = 1.0;    // pixels in a minute
    private var _row as Number = 0;     // the height of a line of text
    private var _top as Number = 0;     // where the scale starts, under the title
    private var _offset as Number = 0;  // the pixel of the day at _top, and where it may go
    private var _min as Number = 0;
    private var _max as Number = 0;

    private var _clock = null;      // moves the red line
    private var _glide = null;
    private var _goal as Number = 0;
    private var _dragY = 0;         // the finger's last place, when it was there, and its speed
    private var _dragAt = 0;
    private var _speed as Float = 0.0;

    function initialize() {
        View.initialize();
    }

    function onShow() as Void {
        _clock = new Timer.Timer();
        (_clock as Timer.Timer).start(method(:tick), 20000, true);
    }

    function onHide() as Void {
        still();
        if (_clock != null) {
            (_clock as Timer.Timer).stop();
            _clock = null;
        }
    }

    function tick() as Void {
        WatchUi.requestUpdate();
    }

    private function events() as Array {
        var sum = Saved.summary();
        if (_today) {
            return Store.events(sum);
        }
        var ev = Store.list(sum, "ev2");
        return Store.prayersHidden() ? Store.withoutPrayers(ev) : ev;
    }

    // ---------- where everything goes ----------

    private function build(dc as Dc, jump as Boolean) as Void {
        _version = Ui.version;
        _row = dc.getFontHeight(Ui.fs) * 34 / 41;
        _top = Ui.height * 17 / 100;
        var ev = events();
        var blocks = [] as Array<TimelineBlock>;
        var group = 0;              // the first of the events that overlap, directly or by another
        var ends = [] as Array<Number>;     // when each column of the group is free
        var until = -1;
        var least = 60;
        for (var i = 0; i < ev.size(); i++) {
            var e = ev[i] as Array;
            var s = Store.minutes(e[0]);
            if (s < 0) {
                continue;
            }
            var en = Store.minutes(e[1]);
            if (en <= s) {
                en = en >= 0 ? 24 * 60 : s + 30;    // past midnight, or no end
            }
            var b = new TimelineBlock(e, s, en);
            if (s >= until) {
                close(blocks, group, ends.size());
                group = blocks.size();
                ends = [] as Array<Number>;
            }
            while (b.col < ends.size() && ends[b.col] > s) {
                b.col++;
            }
            if (b.col < ends.size()) {
                ends[b.col] = en;
            } else {
                ends.add(en);
            }
            until = en > until ? en : until;
            least = en - s < least ? en - s : least;
            blocks.add(b);
        }
        close(blocks, group, ends.size());
        _blocks = blocks;

        // An hour is four lines of text; more on a day with short events, so that theirs fits.
        var hour = _row * 4;
        var need = (_row + 6) * 60 / (least > 0 ? least : 1);
        _ppm = (need > hour ? (need < hour * 7 / 4 ? need : hour * 7 / 4) : hour) / 60.0;

        // From half an hour before the first event to a little after the last.
        var now = Store.nowMinutes();
        var first = blocks.size() > 0 ? blocks[0].from : now;
        var last = blocks.size() > 0 ? lastEnd(blocks) : now;
        if (_today && Ui.live()) {
            first = now < first ? now : first;
            last = now > last ? now : last;
        }
        var page = Ui.height * 80 / 100 - _top;
        _min = ((first - 15) * _ppm).toNumber();
        _max = (last * _ppm).toNumber() - page;
        _max = _max < _min ? _min : _max;
        if (jump) {
            still();
            _offset = _today && Ui.live() ? (now * _ppm).toNumber() - page / 3 : _min;
        }
        clamp();
    }

    private function lastEnd(blocks as Array<TimelineBlock>) as Number {
        var last = 0;
        for (var i = 0; i < blocks.size(); i++) {
            last = blocks[i].to > last ? blocks[i].to : last;
        }
        return last;
    }

    private function close(blocks as Array<TimelineBlock>, group as Number, cols as Number) as Void {
        for (var i = group; i < blocks.size(); i++) {
            blocks[i].cols = cols;
        }
    }

    // ---------- moving ----------

    private function clamp() as Void {
        _offset = _offset > _max ? _max : _offset;
        _offset = _offset < _min ? _min : _offset;
    }

    // UP/DOWN. A swipe sends this too, after the finger (drag) has already moved the day.
    function scroll(hours as Number) as Void {
        if (_dragAt > 0 && System.getTimer() - _dragAt < 600) {
            return;
        }
        glideTo((_glide != null ? _goal : _offset) + (hours * 60 * _ppm).toNumber());
    }

    private function glideTo(goal as Number) as Void {
        goal = goal > _max ? _max : goal;
        _goal = goal < _min ? _min : goal;
        if (_glide == null) {
            _glide = new Timer.Timer();
            (_glide as Timer.Timer).start(method(:step), 50, true);
        }
        step();
    }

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

    function toggleDay() as Void {
        _today = !_today;
        _version = -2;
        WatchUi.requestUpdate();
    }

    // ---------- drawing ----------

    function onUpdate(dc as Dc) as Void {
        Ui.smooth(dc);
        if (_version != Ui.version) {
            build(dc, _version < 0);
        }
        var w = Ui.width;
        var h = Ui.height;
        var c = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();

        var x0 = w * 19 / 100;
        var x1 = w * (Ui.rect ? 97 : 88) / 100;
        var xHour = x0 - w * 3 / 100;
        var now = Store.nowMinutes();
        var live = _today && Ui.live();
        var yNow = _top + (now * _ppm).toNumber() - _offset;

        if (_blocks.size() > 0) {
            // The hours, in the middle of their line; none cut by the title, or by the red dot.
            var hour = (_offset / _ppm / 60).toNumber();
            for (; hour <= 24; hour++) {
                var y = _top + (hour * 60 * _ppm).toNumber() - _offset;
                if (y > h) {
                    break;
                }
                dc.setColor(Palette.LINE, Graphics.COLOR_TRANSPARENT);
                dc.drawLine(x0, y, x1, y);
                if (y > _top + _row / 3 && (!live || (y - yNow).abs() > _row / 2)) {
                    dc.setColor(Palette.DIM, Graphics.COLOR_TRANSPARENT);
                    dc.drawText(xHour, y, Ui.fs, (hour % 24).toString(), Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER);
                }
            }
            for (var i = 0; i < _blocks.size(); i++) {
                block(dc, _blocks[i], x0, x1, live, now, yNow);
            }
            if (live && yNow > _top && yNow < h) {
                dc.setColor(RED, Graphics.COLOR_TRANSPARENT);
                dc.fillCircle(x0 - 4, yNow, w / 70);
            }
        } else {
            dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
            dc.drawText(w / 2, h / 2, Ui.fs, Rtl.line(_today ? "אין אירועים היום" : "אין עדיין לו\"ז למחר"), c);
        }

        var gap = w * 3 / 100;
        // Both days' names, over what scrolls under them; the other one is a tap away.
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.fillRectangle(0, 0, w, _top);
        dc.setColor(_today ? Ui.ACCENT : Palette.DIM, Graphics.COLOR_TRANSPARENT);
        dc.drawText(w / 2 + gap, h * 10 / 100, Ui.fs, Rtl.line("היום"), Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(_today ? Palette.DIM : Ui.ACCENT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(w / 2 - gap, h * 10 / 100, Ui.fs, Rtl.line("מחר"), Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    private function block(dc as Dc, b as TimelineBlock, x0 as Number, x1 as Number, live as Boolean, now as Number,
        yNow as Number) as Void {
        var y0 = _top + (b.from * _ppm).toNumber() - _offset + 1;
        var y1 = _top + (b.to * _ppm).toNumber() - _offset - 1;
        if (y1 <= _top || y0 >= Ui.height) {
            return;
        }
        // Hebrew reads from the right, so the first column is the right one.
        var cw = (x1 - x0) / b.cols;
        var right = x1 - b.col * cw;
        var bw = b.cols > 1 ? cw - 4 : cw;
        var bh = y1 - y0 > 4 ? y1 - y0 : 4;
        var stripe = Ui.width / 80 + 1;
        var over = live && b.to <= now;
        var on = live && b.from <= now && now < b.to;
        var color = Ui.kindColor(b.event);

        var fill = Palette.tint(color, over ? 14 : (on ? 45 : 28));
        dc.setColor(fill, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(right - bw, y0, bw, bh, stripe);
        dc.setColor(over ? Palette.DIAL_OVER : color, Graphics.COLOR_TRANSPARENT);
        dc.fillRoundedRectangle(right - stripe, y0, stripe, bh, stripe / 2);
        if (on) {
            dc.setColor(RED, Graphics.COLOR_TRANSPARENT);
            dc.fillRectangle(right - bw, yNow - 1, bw, 2);
        }

        var rows = bh / _row;
        if (rows == 0) {
            if (bh < _row * 3 / 4) {
                return;
            }
            rows = 1;
        }
        if (b.lines == null) {
            text(dc, b, bw - stripe * 2, rows);
        }
        var lines = b.lines as Array<String>;
        var n = lines.size() + (b.hours.length() > 0 ? 1 : 0);
        // At the card's top, and still on the screen when that has scrolled off.
        var pad = (bh - n * _row) / 2;
        pad = pad > _row / 4 ? _row / 4 : pad;
        var y = (y0 > _top ? y0 : _top) + pad;
        var lowest = y1 - pad - n * _row;
        y = (y > lowest ? lowest : y) + _row / 2;
        var x = right - stripe * 3 / 2;
        var just = Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER;
        for (var i = 0; i < n; i++) {
            var name = i < lines.size();
            var t = name ? lines[i] : b.hours;
            if (on && (y - yNow).abs() < _row / 2) {    // the red line stops short of the text
                var tw = dc.getTextWidthInPixels(t, Ui.fs) + stripe;
                dc.setColor(fill, Graphics.COLOR_TRANSPARENT);
                dc.fillRectangle(x - tw, yNow - 2, tw + stripe / 2, 4);
            }
            dc.setColor(over ? Palette.DIM : (name ? Graphics.COLOR_WHITE : Graphics.COLOR_LT_GRAY), Graphics.COLOR_TRANSPARENT);
            dc.drawText(x, y, Ui.fs, t, just);
            y += _row;
        }
    }

    // The name on as many lines as there is room for (three at most), and the hours under it.
    private function text(dc as Dc, b as TimelineBlock, width as Number, rows as Number) as Void {
        var most = rows > 1 ? rows - 1 : 1;
        b.lines = Rtl.few(dc, b.event[2] as String, Ui.fs, width, most > 3 ? 3 : most);
        if (rows > 1) {
            var s = Rtl.line(b.event[0] + " עד " + b.event[1]);
            if (Store.minutes(b.event[1]) < 0 || dc.getTextWidthInPixels(s, Ui.fs) > width) {
                s = b.event[0] as String;
            }
            b.hours = s;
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
