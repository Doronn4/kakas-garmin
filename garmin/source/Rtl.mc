// Hebrew on the watch. The firmware lays text out with the Unicode bidi algorithm, but
// always in a left-to-right paragraph: Hebrew runs come out right to left, yet a leading
// time or bullet ("10:00", "•") stays at the left and trailing punctuation at the right.
// So lines are wrapped here in reading (logical) order, and each Hebrew line is wrapped
// in RIGHT-TO-LEFT MARKs (U+200F, drawn zero-width), which turns the whole line into one
// right-to-left run: the firmware then puts it in display order, brackets mirrored and
// numbers kept in order.
import Toybox.Graphics;
import Toybox.Lang;

(:glance)
module Rtl {
    function isHeb(c as Char) as Boolean {
        var n = c.toNumber();
        return n >= 0x0590 && n <= 0x05FF;
    }

    function hasHeb(s as String) as Boolean {
        var a = s.toCharArray();
        for (var i = 0; i < a.size(); i++) {
            if (isHeb(a[i])) {
                return true;
            }
        }
        return false;
    }

    // A Hebrew line, ready for drawText.
    function line(s as String) as String {
        var m = (0x200F as Number).toChar().toString();
        return m + s + m;
    }

    function words(s as String) as Array<String> {
        var a = s.toCharArray();
        var res = [] as Array<String>;
        var cur = "";
        for (var i = 0; i < a.size(); i++) {
            if (a[i] == ' ' || a[i] == '\n') {
                if (cur.length() > 0) {
                    res.add(cur);
                    cur = "";
                }
            } else {
                cur += a[i];
            }
        }
        if (cur.length() > 0) {
            res.add(cur);
        }
        return res;
    }

    // `s` wrapped to `width` pixels, in reading order; Hebrew lines marked right to left.
    function wrap(dc as Dc, s as String, font, width as Number) as Array<String> {
        var ws = words(s);
        var rtl = hasHeb(s);
        var space = dc.getTextWidthInPixels(" ", font);
        var lines = [] as Array<String>;
        var cur = "";
        var lw = 0;
        for (var i = 0; i < ws.size(); i++) {
            var w = ws[i];
            var ww = dc.getTextWidthInPixels(w, font);
            if (cur.length() > 0 && lw + space + ww > width) {
                lines.add(rtl ? line(cur) : cur);
                cur = "";
                lw = 0;
            }
            lw += (cur.length() > 0 ? space : 0) + ww;
            cur += (cur.length() > 0 ? " " : "") + w;
        }
        if (cur.length() > 0) {
            lines.add(rtl ? line(cur) : cur);
        }
        return lines;
    }

    // The first line of `s` within `width`, with an ellipsis at its end if there is more.
    function fit(dc as Dc, s as String, font, width as Number) as String {
        var whole = wrap(dc, s, font, width);
        if (whole.size() <= 1) {
            return whole.size() == 1 ? whole[0] : "";
        }
        var first = wrap(dc, s, font, width - dc.getTextWidthInPixels("…", font))[0];
        var heb = hasHeb(s);
        if (heb) {
            first = first.substring(1, first.length() - 1); // without the marks
        }
        // Not "a · b · …": drop a separator left at the end.
        if (first.length() > 2 && first.substring(first.length() - 2, first.length()).equals(" ·")) {
            first = first.substring(0, first.length() - 2);
        }
        // Inside the marks, so the ellipsis ends the right-to-left run (at its left).
        return heb ? line(first + "…") : first + "…";
    }
}
