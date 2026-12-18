// The page: pairing when the watch has no token yet, else the summary as one scrolling
// column: today's schedule, what is open, tomorrow, and recent messages.
import Toybox.Attention;
import Toybox.Background;
import Toybox.Communications;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.PersistedContent;
import Toybox.Timer;
import Toybox.WatchUi;

class MainView extends WatchUi.View {
    private const ACCENT = 0x4FA3FF;
    private const NOW = 0x5BD67A;
    private const WARN = 0xFF8A65;
    private const COLUMN = 300;  // text column width, centred on the round screen
    private const TIME_W = 82;   // the events' time column, at the right of the column

    private var _s;
    private var _l;
    private var _xl;
    // Rows of the page: [text in display order, font, colour, justification, height,
    // inset from the column's right edge, text at the right edge (the time) or null].
    private var _rows = null;
    private var _height = 0;     // of all rows
    private var _offset = 0;
    private var _status = null;  // a message instead of / above the data
    private var _pair = null;    // the server's answer to pair/start
    private var _timer = null;
    private var _busy = false;
    private var _top = 56;       // rows are drawn only inside this band, which the round
    private var _bottom = 398;   // screen shows whole at the column's width

    function initialize() {
        View.initialize();
        _s = WatchUi.loadResource(Rez.Fonts.HebS);
        _l = WatchUi.loadResource(Rez.Fonts.HebL);
        _xl = WatchUi.loadResource(Rez.Fonts.HebXL);
    }

    function onShow() as Void {
        if (!Store.configured()) {
            _status = "צריך להגדיר כתובת שרת (ServerUrl) לפני הבנייה";
        } else if (Store.token() == null) {
            startPairing();
        } else {
            refresh();
        }
    }

    function onHide() as Void {
        stopTimer();
    }

    // ---------- network ----------

    function refresh() as Void {
        var t = Store.token();
        if (!Store.configured() || _busy) {
            return;
        }
        if (t == null) {
            startPairing();
            return;
        }
        _busy = true;
        if (Store.summary() == null) {
            _status = "טוען…";
        }
        _rows = null; // the header says "refreshing"
        WatchUi.requestUpdate();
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
        _rows = null;
        if (code == 200 && data instanceof Dictionary) {
            Store.save(data);
            _status = null;
        } else if (code == 401) {
            Store.setToken(null);
            _rows = null;
            startPairing();
            return;
        } else {
            _status = errorText(code);
            _rows = null;
        }
        WatchUi.requestUpdate();
    }

    function startPairing() as Void {
        stopTimer();
        _pair = null;
        _status = "מתחבר לשרת…";
        _rows = null;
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
        _offset = 0;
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

    function scroll(dir as Number) as Void {
        var band = _bottom - _top;
        var max = _height - band;
        _offset += dir * band * 2 / 3;
        if (_offset > max) {
            _offset = max;
        }
        if (_offset < 0) {
            _offset = 0;
        }
        WatchUi.requestUpdate();
    }

    // ---------- drawing ----------

    function onUpdate(dc as Dc) as Void {
        var size = dc.getHeight();
        _top = size * 56 / 454;
        _bottom = size - _top;
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        if (_pair != null) {
            drawPairing(dc);
            return;
        }
        if (_rows == null) {
            build(dc);
        }
        var band = _bottom - _top;
        if (_offset > _height - band) {
            _offset = _height - band;
        }
        if (_offset < 0) {
            _offset = 0;
        }
        var cx = dc.getWidth() / 2;
        var right = cx + COLUMN / 2;
        var y = _top - _offset;
        for (var i = 0; i < _rows.size(); i++) {
            var r = (_rows as Array)[i] as Array;
            var h = r[4] as Number;
            if (y >= _top - 1 && y + h <= _bottom + 1) {
                var mid = y + h / 2;
                dc.setColor(r[2] as Number, Graphics.COLOR_TRANSPARENT);
                if (r[3] == Graphics.TEXT_JUSTIFY_CENTER) {
                    dc.drawText(cx, mid, r[1], r[0] as String, Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
                } else {
                    dc.drawText(right - (r[5] as Number), mid, r[1], r[0] as String, Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER);
                }
                if (r[6] != null) {
                    dc.drawText(right, mid, r[1], r[6] as String, Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER);
                }
            }
            y += h;
        }
        drawScrollbar(dc, band);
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
        dc.setColor(0x333333, Graphics.COLOR_TRANSPARENT);
        dc.drawArc(cx, cy, r, Graphics.ARC_COUNTER_CLOCKWISE, 360 - span / 2, span / 2);
        dc.setColor(ACCENT, Graphics.COLOR_TRANSPARENT);
        dc.drawArc(cx, cy, r, Graphics.ARC_COUNTER_CLOCKWISE, (top - thumb + 360) % 360, (top + 360) % 360);
        dc.setPenWidth(1);
    }

    private function drawPairing(dc as Dc) as Void {
        var cx = dc.getWidth() / 2;
        var c = Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER;
        dc.setColor(ACCENT, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, 80, _l, Rtl.fit(dc, "חיבור לקקסיה", _l, 300), c);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, 140, _s, Rtl.fit(dc, "בטלפון, היכנסו אל", _s, 340), c);
        // The address in two lines if it is too wide: break after its first dot.
        var url = _pair.get("url") instanceof String ? _pair.get("url") as String : "";
        var y = 182;
        if (dc.getTextWidthInPixels(url, _s) > 380 && url.find(".") != null) {
            var dot = url.find(".") as Number;
            dc.drawText(cx, y, _s, url.substring(0, dot + 1), c);
            y += 38;
            dc.drawText(cx, y, _s, url.substring(dot + 1, url.length()), c);
        } else {
            dc.drawText(cx, y, _s, url, c);
        }
        dc.drawText(cx, y + 46, _s, Rtl.fit(dc, "והקלידו את הקוד:", _s, 340), c);
        dc.setColor(ACCENT, Graphics.COLOR_TRANSPARENT);
        var code = _pair.get("user_code") instanceof String ? _pair.get("user_code") as String : "";
        dc.drawText(cx, y + 112, _xl, code, c);
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(cx, y + 176, _s, Rtl.fit(dc, "+ קוד חיבור מהסימנייה", _s, 300), c);
    }

    // All rows, wrapped once per summary.
    private function build(dc as Dc) as Void {
        _rows = [];
        var sum = Store.summary();
        var center = Graphics.TEXT_JUSTIFY_CENTER;
        var right = Graphics.TEXT_JUSTIFY_RIGHT;

        add(dc, "קקסיה", _l, ACCENT, center);
        if (_busy) {
            add(dc, "מרענן…", _s, Graphics.COLOR_LT_GRAY, center);
        } else if (sum != null && sum.get("upd") instanceof String) {
            add(dc, "עודכן " + sum.get("upd"), _s, Graphics.COLOR_LT_GRAY, center);
        }
        if (_status != null) {
            add(dc, _status, _s, WARN, center);
        }
        if (sum == null) {
            finish();
            return;
        }
        var stale = !Store.today().equals(sum.get("day"));

        gap();
        add(dc, stale ? "לו\"ז (לא עדכני)" : "היום", _l, ACCENT, right);
        events(dc, Store.list(sum, "ev"), !stale);

        gap();
        add(dc, "לטיפול", _l, ACCENT, right);
        var any = false;
        if (Store.num(sum, "inq") > 0) {
            add(dc, "פניות שלא נקראו: " + Store.num(sum, "inq"), _s, Graphics.COLOR_WHITE, right);
            any = true;
        }
        if (Store.num(sum, "lt") > 0) {
            add(dc, "משימות לוגיסטיקה: " + Store.num(sum, "lt"), _s, Graphics.COLOR_WHITE, right);
            var tasks = Store.list(sum, "ltl");
            for (var i = 0; i < tasks.size(); i++) {
                var t = tasks[i] as Array;
                add(dc, "• " + join([t[0], t[1], t[2]]), _s, Graphics.COLOR_LT_GRAY, right);
            }
            any = true;
        }
        if (Store.num(sum, "pl") > 0) {
            add(dc, "סקרים פתוחים: " + Store.num(sum, "pl"), _s, Graphics.COLOR_WHITE, right);
            var polls = Store.list(sum, "pll");
            for (var i = 0; i < polls.size(); i++) {
                add(dc, "• " + polls[i], _s, Graphics.COLOR_LT_GRAY, right);
            }
            any = true;
        }
        if (Store.num(sum, "fm") > 0) {
            add(dc, "טפסים למילוי: " + Store.num(sum, "fm"), _s, Graphics.COLOR_WHITE, right);
            var forms = Store.list(sum, "fml");
            for (var i = 0; i < forms.size(); i++) {
                add(dc, "• " + forms[i], _s, Graphics.COLOR_LT_GRAY, right);
            }
            any = true;
        }
        if (!any) {
            add(dc, "אין משהו פתוח", _s, Graphics.COLOR_LT_GRAY, right);
        }

        if (sum.get("ev2") instanceof Array) {
            gap();
            add(dc, "מחר", _l, ACCENT, right);
            events(dc, Store.list(sum, "ev2"), false);
        }

        var msgs = Store.list(sum, "msg");
        if (msgs.size() > 0) {
            gap();
            add(dc, "הודעות", _l, ACCENT, right);
            for (var i = 0; i < msgs.size(); i++) {
                var m = msgs[i] as Array;
                if (m[0] instanceof String && (m[0] as String).length() > 0) {
                    add(dc, m[0] as String, _s, ACCENT, right);
                }
                add(dc, m[1] as String, _s, Graphics.COLOR_WHITE, right);
                gap();
            }
        }
        add(dc, "START לרענון", _s, Graphics.COLOR_DK_GRAY, center);
        finish();
    }

    // Events: the start time in its own column, the title beside it, and under the title
    // the end and the location. Past events grey, the one now green.
    private function events(dc as Dc, ev as Array, today as Boolean) as Void {
        if (ev.size() == 0) {
            add(dc, "אין אירועים", _s, Graphics.COLOR_LT_GRAY, Graphics.TEXT_JUSTIFY_RIGHT);
            return;
        }
        var now = Store.nowMinutes();
        // Today, what is over folds into one line: the page opens on now and next.
        var done = 0;
        if (today) {
            for (var i = 0; i < ev.size(); i++) {
                var e = ev[i] as Array;
                var start = Store.minutes(e[0]);
                var end = Store.minutes(e[1]);
                if ((end >= 0 && end <= now) || (end < 0 && start >= 0 && start + 60 <= now)) {
                    done++;
                }
            }
        }
        if (done > 0) {
            var text = done == ev.size() ? "האירועים של היום הסתיימו" : (done == 1 ? "אירוע אחד הסתיים" : "הסתיימו " + done + " אירועים");
            add(dc, text, _s, Graphics.COLOR_DK_GRAY, Graphics.TEXT_JUSTIFY_RIGHT);
        }
        for (var i = 0; i < ev.size(); i++) {
            var e = ev[i] as Array;
            var start = Store.minutes(e[0]);
            var end = Store.minutes(e[1]);
            if (today && ((end >= 0 && end <= now) || (end < 0 && start >= 0 && start + 60 <= now))) {
                continue;
            }
            var color = Graphics.COLOR_WHITE;
            var past = false;
            var isNow = today && start >= 0 && start <= now && (end < 0 || now < end);
            if (isNow) {
                color = NOW;
            }
            var lines = Rtl.wrap(dc, e[2] as String, _s, COLUMN - TIME_W);
            for (var j = 0; j < lines.size(); j++) {
                _rows.add([lines[j], _s, color, Graphics.TEXT_JUSTIFY_RIGHT, 38, TIME_W, j == 0 ? e[0] : null]);
            }
            var more = (e[1] as String).length() > 0 ? "עד " + e[1] : "";
            if (isNow) {
                more = more.length() > 0 ? "עכשיו · " + more : "עכשיו";
            }
            if (e.size() > 3 && e[3] instanceof String && (e[3] as String).length() > 0) {
                more += (more.length() > 0 ? " · " : "") + e[3];
            }
            if (more.length() > 0) {
                var sub = Rtl.wrap(dc, more, _s, COLUMN - TIME_W);
                for (var j = 0; j < sub.size(); j++) {
                    _rows.add([sub[j], _s, past ? Graphics.COLOR_DK_GRAY : (isNow ? NOW : Graphics.COLOR_LT_GRAY), Graphics.TEXT_JUSTIFY_RIGHT, 34, TIME_W, null]);
                }
            }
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

    private function add(dc as Dc, text as String, font, color as Number, just as Number) as Void {
        var h = font == _xl ? 64 : (font == _l ? 50 : 38);
        var lines = Rtl.wrap(dc, text, font, COLUMN);
        for (var i = 0; i < lines.size(); i++) {
            _rows.add([lines[i], font, color, just, h, 0, null]);
        }
    }

    private function gap() as Void {
        _rows.add(["", _s, Graphics.COLOR_BLACK, Graphics.TEXT_JUSTIFY_CENTER, 14, 0, null]);
    }

    private function finish() as Void {
        _height = 0;
        for (var i = 0; i < _rows.size(); i++) {
            _height += ((_rows as Array)[i] as Array)[4] as Number;
        }
    }
}

class MainDelegate extends WatchUi.BehaviorDelegate {
    private var _view as MainView;

    function initialize(view as MainView) {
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

    function onSelect() as Boolean {
        _view.refresh();
        return true;
    }

    function onMenu() as Boolean {
        // In English: menus use the system font, which has no Hebrew.
        var menu = new WatchUi.Menu2({ :title => "Kakas" });
        menu.addItem(new WatchUi.MenuItem("Refresh", null, :refresh, null));
        menu.addItem(new WatchUi.MenuItem("Disconnect", "Unpair this watch", :unpair, null));
        WatchUi.pushView(menu, new KakasMenuDelegate(_view), WatchUi.SLIDE_UP);
        return true;
    }
}

class KakasMenuDelegate extends WatchUi.Menu2InputDelegate {
    private var _view as MainView;

    function initialize(view as MainView) {
        Menu2InputDelegate.initialize();
        _view = view;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        WatchUi.popView(WatchUi.SLIDE_DOWN);
        if (item.getId() == :refresh) {
            _view.refresh();
        } else if (item.getId() == :unpair) {
            WatchUi.pushView(new WatchUi.Confirmation("Unpair watch?"), new UnpairConfirm(_view), WatchUi.SLIDE_UP);
        }
    }
}

class UnpairConfirm extends WatchUi.ConfirmationDelegate {
    private var _view as MainView;

    function initialize(view as MainView) {
        ConfirmationDelegate.initialize();
        _view = view;
    }

    function onResponse(response as WatchUi.Confirm) as Boolean {
        if (response == WatchUi.CONFIRM_YES) {
            _view.unpair();
        }
        return true;
    }
}
