// The glance: the event now or next ("10:00 שיעור ניווט"), and under it what is open
// ("פניות 1 · משימות 2"). Right-aligned, in Hebrew.
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.System;
import Toybox.WatchUi;

(:glance)
class KakasGlance extends WatchUi.GlanceView {
    private var _font;

    function initialize() {
        GlanceView.initialize();
        _font = WatchUi.loadResource(Rez.Fonts.HebG);
    }

    function onUpdate(dc as Dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.clear();
        var w = dc.getWidth();
        var h = dc.getHeight();
        var sum = Store.summary();
        var next = Store.nextLine(sum);
        var second = Store.countsLine(sum);
        var just = Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER;
        // What is on now is green, as on the page.
        if (next.find("עכשיו") == 0) {
            dc.setColor(0x5BD67A, Graphics.COLOR_TRANSPARENT);
        }
        // The glance is a rectangle at the top of the round screen: its right end is
        // hidden by the edge, the more so the higher the row.
        if (second.length() == 0 || h < 64) {
            var r = right(w, h / 2);
            dc.drawText(r, h / 2, _font, Rtl.fit(dc, next, _font, r), just);
            return;
        }
        var r1 = right(w, h / 3);
        var r2 = right(w, h * 3 / 4);
        dc.drawText(r1, h / 3, _font, Rtl.fit(dc, next, _font, r1), just);
        // An old summary says so in the second line, in orange.
        dc.setColor(Store.old(sum) ? 0xFF8A65 : Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(r2, h * 3 / 4, _font, Rtl.fit(dc, second, _font, r2), just);
    }

    // Where a row centred at `y` can end on the right and still be seen whole: the round
    // screen's edge a few pixels above the row's middle (where the letters' tops are).
    // The glance's place on the screen is the device's: these are from its simulator
    // files; another device is taken to have the glance end at the screen's right edge.
    private function right(w as Number, y as Number) as Number {
        var sw = System.getDeviceSettings().screenWidth;
        var x0 = sw - w;
        var y0 = 4;
        if (sw == 454) {        // Forerunner 965
            x0 = 132;
            y0 = 2;
        } else if (sw == 416) { // Venu 2
            x0 = 128;
            y0 = 8;
        } else if (sw == 390 && w == 260) { // vivoactive 5: same screen as the 6, narrower glance
            x0 = 120;
            y0 = 3;
        } else if (sw == 390) { // vivoactive 6 (its glance is 274 wide)
            x0 = 97;
            y0 = 4;
        }
        var r = sw / 2.0;
        var dy = r - (y0 + y - 6);
        var edge = r + Math.sqrt(r * r - dy * dy) - x0 - 4;
        return edge < w ? edge.toNumber() : w;
    }
}
