// The glance of the 240 px watches (Forerunner 245 Music, 745, 945). It says what the others' does
// (Glance.mc) in plain lines: they have 28 KB for the glance and the background's code together.
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.WatchUi;

(:glance, :fewcolor)
class KakasGlance extends WatchUi.GlanceView {
    private var _font;

    function initialize() {
        GlanceView.initialize();
        _font = WatchUi.loadResource(Rez.Fonts.HebG);
    }

    function onUpdate(dc as Dc) as Void {
        var now = Store.nowMinutes();
        var sum = Store.glance();
        var today = sum != null && Store.linked() && Store.today().equals(sum.get("day"));
        var ev = today ? Store.events(sum) : [];
        var top = Store.current(ev, now);
        var name = Store.nextLine(sum);
        var left = "";
        var color = 0x5BD67A;
        var more = "";
        if (top.size() > 0) {
            var e = ev[top[0]] as Array;
            var start = Store.minutes(e[0]);
            name = e[2] as String;
            if (start > now) {
                left = "בעוד " + Store.span(start - now);
                color = 0x4FA3FF;
            } else {
                left = Store.minutes(e[1]) < 0 ? "עכשיו" : "עוד " + Store.span(Store.minutes(e[1]) - now);
            }
            if (top.size() > 1) {
                more = "+ " + (ev[top[1]] as Array)[2];
            }
        } else if (today) {
            more = "פתוחים: " + Store.total(sum);
        }
        var warn = Store.old(sum);
        if (warn) {
            more = "עודכן " + (sum as Dictionary).get("upd");
        }

        // The name on two lines if it needs them and there is room.
        var rows = (left.length() > 0 ? 1 : 0) + (more.length() > 0 ? 1 : 0);
        var w = right(dc, rows + 1);
        var lines = [Rtl.fit(dc, name, _font, w)] as Array<String>;
        if (rows < 2 && Rtl.split(dc, name, _font, w, 2).size() > 1) {
            w = right(dc, rows + 2);
            lines = Rtl.few(dc, name, _font, w, 2);
        }
        rows += lines.size();
        var y = dc.getHeight() / 2 - (rows - 1) * row(dc) / 2;
        for (var i = 0; i < lines.size(); i++) {
            y = text(dc, w, y, lines[i], Graphics.COLOR_WHITE);
        }
        y = text(dc, w, y, Rtl.fit(dc, left, _font, w), color);
        text(dc, w, y, Rtl.fit(dc, more, _font, w), warn ? 0xFF8A65 : Graphics.COLOR_LT_GRAY);
    }

    private function row(dc as Dc) as Number {
        return dc.getFontHeight(_font) * 34 / 41;
    }

    // Draws a line, and says where the next one goes.
    private function text(dc as Dc, x as Number, y as Number, s as String, color as Number) as Number {
        if (s.length() == 0) {
            return y;
        }
        dc.setColor(color, Graphics.COLOR_TRANSPARENT);
        dc.drawText(x, y, _font, s, Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER);
        return y + row(dc);
    }

    // Where the lines end on the right: the round screen's edge at the first of `rows` lines.
    // The glance's place is from simulator.json: the 945's is 161 wide (its file says y = -2,
    // which cuts more than the screen does), the 245 Music's and the 745's 151.
    private function right(dc as Dc, rows as Number) as Number {
        var w = dc.getWidth();
        var dy = 126 - (w == 161 ? 4 : 9) - dc.getHeight() / 2 + (rows - 1) * row(dc) / 2;
        var x = 116 + Math.sqrt(14400 - dy * dy).toNumber() - (w == 161 ? 71 : 70);
        return x < w ? x : w;
    }
}
