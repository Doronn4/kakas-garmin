// The day on an hour scale: a dark card for each event, as tall as it is long, with a stripe in its
// kind's colour, its name and its hours, and a red line at now. Events at the same time share the
// width. It follows the finger; UP/DOWN: an hour earlier or later. A tap on a card opens it in full.
// A swipe to the side, a tap on the days' names or START: today or tomorrow, each a view of its own.
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.Time.Gregorian;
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

    private var _today as Boolean;
    private var _live = false;      // the day shown is really today
    private var _old = false;       // the data is from an earlier day
    private var _names as Array<String> = ["", ""] as Array<String>;    // the two days
    private var _minute = -1;       // the one these are from
    private var _blocks as Array<TimelineBlock> = [] as Array<TimelineBlock>;
    private var _version = -1;      // Ui.version the blocks are from
    private var _ppm as Float = 1.0;    // pixels in a minute
    private var _row as Number = 0;     // the height of a line of text
    private var _top as Number = 0;     // where the scale starts, under the title
    private var _x0 as Number = 0;      // the cards' left and right
    private var _x1 as Number = 0;
    private var _offset as Number = 0;  // the pixel of the day at _top, and where it may go
    private var _min as Number = 0;
    private var _max as Number = 0;

    private var _glide = null;
    private var _goal as Number = 0;
    private var _dragY = 0;         // the finger's last place, when it was there, and its speed
    private var _dragAt = 0;
    private var _fromX = 0;         // where the drag began, and its way: 1 sideways, 2 up or down
    private var _fromY = 0;
    private var _axis = 0;
    private var _moving = false;    // under the finger
    private var _speed as Float = 0.0;

    function initialize(today as Boolean) {
        View.initialize();
        _today = today;
    }

    function onHide() as Void {
        still();
    }

    // The two days' names, and if the one shown is today. Data from yesterday, before the phone
    // brought today's, is shown with its date, and its "tomorrow" is today.
    private function days() as Void {
        var sum = Saved.summary();
        var day = sum == null ? null : sum.get("day");
        _names = ["היום", "מחר"] as Array<String>;
        _live = _today;
        _old = false;
        if (!(day instanceof String) || day.length() < 10 || day.equals(Store.today())) {
            return;
        }
        _old = true;
        var next = Gregorian.moment({ :year => day.substring(0, 4).toNumber(), :month => day.substring(5, 7).toNumber(),
            :day => day.substring(8, 10).toNumber(), :hour => 12 }).add(new Time.Duration(86400));
        var i = Gregorian.utcInfo(next, Time.FORMAT_SHORT);
        var mm = (i.month as Number).format("%02d");
        var dd = i.day.format("%02d");
        _live = !_today && Store.today().equals(i.year + "-" + mm + "-" + dd);
        _names = [day.substring(8, 10) + "." + day.substring(5, 7),
            Store.today().equals(i.year + "-" + mm + "-" + dd) ? "היום" : dd + "." + mm] as Array<String>;
    }

    function heading() as String {
        return _names[_today ? 0 : 1];
    }

    function isLive() as Boolean {
        return _live;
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
        _x0 = Ui.width * 19 / 100;
        _x1 = Ui.width * (Ui.rect ? 97 : 88) / 100;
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
            var en = Store.end(e);
            if (en <= s) {
                en = s + 30;        // it does not say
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
        if (_live) {
            first = now < first ? now : first;
            last = now > last ? now : last;
        }
        var page = Ui.height * 80 / 100 - _top;
        _min = ((first - 15) * _ppm).toNumber();
        _max = (last * _ppm).toNumber() - page;
        _max = _max < _min ? _min : _max;
        if (jump) {
            still();
            _offset = _live ? (nearest(blocks, now, (page / 3 / _ppm).toNumber()) * _ppm).toNumber() - page / 3 : _min;
        }
        clamp();
    }

    // The minute to open at: now, or if no card would be on the screen (`third` of it is before
    // that minute), where the next event starts, or the last one ended.
    private function nearest(blocks as Array<TimelineBlock>, now as Number, third as Number) as Number {
        var next = -1;
        for (var i = 0; i < blocks.size(); i++) {
            var b = blocks[i];
            if (b.to > now - third && b.from < now + 2 * third) {
                return now;
            }
            if (b.from > now && next < 0) {
                next = b.from;
            }
        }
        return next >= 0 ? next : (blocks.size() > 0 ? lastEnd(blocks) : now);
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

    // The day follows an up or down drag, and glides on when it is let go. For a sideways one:
    // when it ends, -1 for one to the left and 1 to the right; else 0.
    function drag(start as Boolean, stop as Boolean, x as Number, y as Number) as Number {
        var now = System.getTimer();
        if (start) {
            still();
            _speed = 0.0;
            _fromX = x;
            _fromY = y;
            _axis = 0;
        } else {
            var dx = x - _fromX;
            if (_axis == 0) {
                var dy = (y - _fromY).abs();
                if (dx.abs() < 12 && dy < 12) {
                    return 0;
                }
                _axis = dx.abs() > dy ? 1 : 2;
            }
            if (_axis == 1) {
                return stop && dx.abs() > Ui.width / 6 ? (dx < 0 ? -1 : 1) : 0;
            }
            _moving = !stop;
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
            if (stop) {
                if (_speed.abs() > 0.15) {
                    glideTo(_offset + (_speed * 260).toNumber());
                } else {
                    WatchUi.requestUpdate();    // once more, with smooth edges
                }
            }
        }
        _dragY = y;
        _dragAt = now;
        return 0;
    }

    // ---------- taps ----------

    function isToday() as Boolean {
        return _today;
    }

    function onTitle(y as Number) as Boolean {
        return y < _top;
    }

    // The event of the card at a tap, or of the nearest within a finger's reach (a short event's
    // card is thin), or null.
    function eventAt(x as Number, y as Number) as Array? {
        var best = null;
        var least = Ui.width / 20;
        for (var i = 0; i < _blocks.size(); i++) {
            var b = _blocks[i];
            var cw = (_x1 - _x0) / b.cols;
            var right = _x1 - b.col * cw;
            if (x > right || x <= right - cw) {
                continue;
            }
            var y0 = _top + (b.from * _ppm).toNumber() - _offset;
            var y1 = _top + (b.to * _ppm).toNumber() - _offset;
            var d = y < y0 ? y0 - y : (y > y1 ? y - y1 : 0);
            if (d < least) {
                least = d;
                best = b.event;
            }
        }
        return best;
    }

    // ---------- drawing ----------

    function onUpdate(dc as Dc) as Void {
        var now = Store.nowMinutes();
        if (_minute != now || _version != Ui.version) {
            _minute = now;
            days();
        }
        if (_version != Ui.version) {
            build(dc, _version < 0);
        }
        var w = Ui.width;
        var h = Ui.height;
        var c = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();

        // Smooth edges take the watch longer to draw: not while it moves.
        if (_glide == null && !_moving) {
            Ui.smooth(dc);
        }
        var x0 = _x0;
        var x1 = _x1;
        var xHour = x0 - w * 3 / 100;
        var live = _live;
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
            if (live && yNow > _top && yNow < h) {
                // Under the cards: the ones on now draw it themselves, clear of their text.
                dc.setColor(RED, Graphics.COLOR_TRANSPARENT);
                dc.fillRectangle(x0, yNow - 1, x1 - x0, 2);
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
            dc.drawText(w / 2, h / 2, Ui.fs, Rtl.line(_old ? "אין אירועים" : (_today ? "אין אירועים היום" : "אין עדיין לו\"ז למחר")), c);
        }

        var gap = w * 3 / 100;
        // Both days' names, over what scrolls under them. Tomorrow is at the right, where a swipe
        // to the left brings it from.
        dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_BLACK);
        dc.fillRectangle(0, 0, w, _top);
        dc.setColor(_today ? (_old ? Ui.WARN : Ui.ACCENT) : Palette.DIM, Graphics.COLOR_TRANSPARENT);
        dc.drawText(w / 2 - gap, h * 10 / 100, Ui.fs, Rtl.line(_names[0]), Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(_today ? Palette.DIM : Ui.ACCENT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(w / 2 + gap, h * 10 / 100, Ui.fs, Rtl.line(_names[1]), Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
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

        if (bw < _row * 3 / 2) {
            return;     // very many at once: no room for a word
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
        most = most > 3 ? 3 : most;
        var words = Rtl.words(b.event[2] as String);
        var wide = false;
        for (var i = 0; i < words.size() && i < most && !wide; i++) {
            wide = dc.getTextWidthInPixels(words[i], Ui.fs) > width;
        }
        if (wide) {
            // A narrow card (three at once): a word on each line, cut at its end ("אסל…"), which
            // reads better than one that goes on in the next line.
            var lines = [] as Array<String>;
            for (var i = 0; i < words.size() && i < most; i++) {
                lines.add(Rtl.fit(dc, words[i], Ui.fs, width));
            }
            b.lines = lines;
        } else {
            b.lines = Rtl.few(dc, b.event[2] as String, Ui.fs, width, most);
        }
        if (rows > 1) {
            var s = Rtl.line(b.event[0] + " עד " + b.event[1]);
            if (Store.end(b.event) < 0 || dc.getTextWidthInPixels(s, Ui.fs) > width) {
                s = b.event[0] as String;
            }
            b.hours = s;
        }
    }
}

class TimelineDelegate extends WatchUi.BehaviorDelegate {
    private var _view as TimelineView;
    private var _main as MainView;
    private var _depth as Number;    // screens over the home screen, this one included

    // When a swipe last changed the day. A swipe comes as a drag, and then as a swipe or BACK:
    // the second must not count again, and it goes to the new day's screen.
    private static var _turned as Number = -1000;

    function initialize(view as TimelineView, main as MainView, depth as Number) {
        BehaviorDelegate.initialize();
        _view = view;
        _main = main;
        _depth = depth;
    }

    private function justTurned() as Boolean {
        var ms = System.getTimer() - _turned;
        return ms >= 0 && ms < 500;
    }

    // To the other day, sliding the way the finger went.
    private function turn() as Void {
        _turned = System.getTimer();
        var today = !_view.isToday();
        var v = new TimelineView(today);
        WatchUi.switchToView(v, new TimelineDelegate(v, _main, _depth), today ? WatchUi.SLIDE_RIGHT : WatchUi.SLIDE_LEFT);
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
        var at = evt.getCoordinates();
        var way = _view.drag(t == WatchUi.DRAG_TYPE_START, t == WatchUi.DRAG_TYPE_STOP, at[0], at[1]);
        if (way != 0 && (way < 0) == _view.isToday() && !justTurned()) {
            turn();
        }
        return true;
    }

    // A swipe to the right is BACK on these watches: from tomorrow it goes to today, from
    // today it closes the timeline (false: the system's own).
    function onSwipe(evt as WatchUi.SwipeEvent) as Boolean {
        if (justTurned()) {
            return true;
        }
        var d = evt.getDirection();
        if (_view.isToday() ? d == WatchUi.SWIPE_LEFT : d == WatchUi.SWIPE_RIGHT) {
            turn();
            return true;
        }
        return false;
    }

    function onBack() as Boolean {
        return justTurned();
    }

    // Not handled here, so that a tap comes to onTap and START to onKey (see CLAUDE.md).
    function onSelect() as Boolean {
        return false;
    }

    // A card opens in full; the days' names change the day.
    function onTap(evt as WatchUi.ClickEvent) as Boolean {
        var at = evt.getCoordinates();
        if (_view.onTitle(at[1])) {
            turn();
            return true;
        }
        var e = _view.eventAt(at[0], at[1]);
        if (e != null) {
            var v = new SectionView(0, e);
            if (!_view.isToday() || !_view.isLive()) {
                v.ofDay(_view.heading(), _view.isLive());
            }
            WatchUi.pushView(v, new SectionDelegate(v, _main, _depth + 1), WatchUi.SLIDE_LEFT);
        }
        return true;
    }

    function onKey(evt as WatchUi.KeyEvent) as Boolean {
        if (evt.getKey() == WatchUi.KEY_ENTER) {
            turn();
            return true;
        }
        return false;
    }
}
