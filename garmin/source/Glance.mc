// The glance: the event now or next ("10:00 שיעור ניווט"), and under it what is open
// ("פניות 1 · משימות 2"). Right-aligned, in Hebrew.
import Toybox.Graphics;
import Toybox.Lang;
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
        // hidden by the bezel, the more so the higher the row. Measured in the simulator.
        if (second.length() == 0 || h < 64) {
            var r = w - h * 3 / 11;
            dc.drawText(r, h / 2, _font, Rtl.fit(dc, next, _font, r), just);
            return;
        }
        var r1 = w - h * 9 / 20;
        var r2 = w - h / 10;
        dc.drawText(r1, h / 3, _font, Rtl.fit(dc, next, _font, r1), just);
        // An old summary says so in the second line, in orange.
        dc.setColor(Store.old(sum) ? 0xFF8A65 : Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(r2, h * 3 / 4, _font, Rtl.fit(dc, second, _font, r2), just);
    }
}
