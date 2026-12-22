// The glance: the event now or next ("10:00 שיעור ניווט"), and under it what is open
// ("פניות 1 · משימות 2"), or the other event when two are on at once. Right-aligned, in Hebrew.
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
        var sum = Store.glance();
        var next = Store.nextLine(sum);
        // Two events at once: the second line is the other one, not what is open.
        var also = Store.alsoLine(sum);
        var second = also.length() > 0 ? also : Store.countsLine(sum);
        var just = Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER;
        // What is on now is green, as on the page.
        var on = next.find("עכשיו") == 0;
        if (on) {
            dc.setColor(0x5BD67A, Graphics.COLOR_TRANSPARENT);
        }
        // The glance is a rectangle at the top of the round screen: its right end is
        // hidden by the edge, the more so the higher the row.
        if (second.length() == 0 || h < 2 * dc.getFontHeight(_font)) {
            var r = right(w, h / 2);
            dc.drawText(r, h / 2, _font, Rtl.fit(dc, next, _font, r), just);
            return;
        }
        var r1 = right(w, h / 3);
        var r2 = right(w, h * 3 / 4);
        dc.drawText(r1, h / 3, _font, Rtl.fit(dc, next, _font, r1), just);
        // An old summary says so in the second line, in orange.
        dc.setColor(Store.old(sum) ? 0xFF8A65 : (on && also.length() > 0 ? 0x5BD67A : Graphics.COLOR_LT_GRAY), Graphics.COLOR_TRANSPARENT);
        dc.drawText(r2, h * 3 / 4, _font, Rtl.fit(dc, second, _font, r2), just);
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
        } else if (sw == 240 && w == 161) { // Forerunner 945 (its simulator.json says -2,
            x0 = 71;                     // which cuts more than the screen does)
            y0 = 4;
        } else if (sw == 240) {          // Forerunner 245 Music and 745 (151 wide)
            x0 = 70;
            y0 = 9;
        }
        var r = sw / 2.0;
        var dy = r - (y0 + y - 6);
        var edge = r + Math.sqrt(r * r - dy * dy) - x0 - 4;
        return edge < w ? edge.toNumber() : w;
    }
}
