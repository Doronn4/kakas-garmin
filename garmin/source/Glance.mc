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
        var first = Rtl.fit(dc, Store.nextLine(sum), _font, w);
        var second = Store.countsLine(sum);
        var just = Graphics.TEXT_JUSTIFY_RIGHT | Graphics.TEXT_JUSTIFY_VCENTER;
        if (second.length() == 0 || h < 64) {
            dc.drawText(w, h / 2, _font, first, just);
            return;
        }
        dc.drawText(w, h * 3 / 10, _font, first, just);
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        dc.drawText(w, h * 3 / 4, _font, Rtl.fit(dc, second, _font, w), just);
    }
}
