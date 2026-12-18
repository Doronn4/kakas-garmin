// Hebrew on a watch that only draws left to right: words are wrapped in reading order,
// then each line is put in display order. Line by line, the words go right to left; in
// each word the characters are reversed and brackets mirrored, but runs of digits and
// Latin ("10:00", "3G") keep their order.
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.StringUtil;

(:glance)
module Rtl {
    function isHeb(c as Char) as Boolean {
        var n = c.toNumber();
        return n >= 0x0590 && n <= 0x05FF;
    }

    // Digits, Latin letters and the marks inside numbers and times: 10:00, 18.12, 1/2, 50%.
    function isLtr(c as Char) as Boolean {
        var n = c.toNumber();
        return (n >= 48 && n <= 58) || (n >= 65 && n <= 90) || (n >= 97 && n <= 122) || n == 46 || n == 47 || n == 37;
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

    function mirror(c as Char) as Char {
        if (c == '(') { return ')'; }
        if (c == ')') { return '('; }
        if (c == '[') { return ']'; }
        if (c == ']') { return '['; }
        if (c == '<') { return '>'; }
        if (c == '>') { return '<'; }
        return c;
    }

    // One Hebrew word in display order.
    function visualWord(w as String) as String {
        var a = w.toCharArray();
        var out = [] as Array<Char>;
        var i = a.size() - 1;
        while (i >= 0) {
            if (isLtr(a[i])) {
                var j = i;
                while (j >= 0 && isLtr(a[j])) {
                    j--;
                }
                for (var k = j + 1; k <= i; k++) {
                    out.add(a[k]);
                }
                i = j;
            } else {
                out.add(mirror(a[i]));
                i--;
            }
        }
        return StringUtil.charArrayToString(out);
    }

    function words(s as String) as Array<String> {
        var a = s.toCharArray();
        var res = [] as Array<String>;
        var cur = [] as Array<Char>;
        for (var i = 0; i < a.size(); i++) {
            if (a[i] == ' ' || a[i] == '\n') {
                if (cur.size() > 0) {
                    res.add(StringUtil.charArrayToString(cur));
                    cur = [] as Array<Char>;
                }
            } else {
                cur.add(a[i]);
            }
        }
        if (cur.size() > 0) {
            res.add(StringUtil.charArrayToString(cur));
        }
        return res;
    }

    function join(ws as Array<String>, rtl as Boolean) as String {
        var s = "";
        var n = ws.size();
        for (var i = 0; i < n; i++) {
            s += (i > 0 ? " " : "") + (rtl ? ws[n - 1 - i] : ws[i]);
        }
        return s;
    }

    // `s` wrapped to `width` pixels, each line in display order.
    function wrap(dc as Dc, s as String, font, width as Number) as Array<String> {
        var ws = words(s);
        var rtl = hasHeb(s);
        var space = dc.getTextWidthInPixels(" ", font);
        var lines = [] as Array<String>;
        var line = [] as Array<String>;
        var lw = 0;
        for (var i = 0; i < ws.size(); i++) {
            var w = rtl ? visualWord(ws[i]) : ws[i];
            var ww = dc.getTextWidthInPixels(w, font);
            if (line.size() > 0 && lw + space + ww > width) {
                lines.add(join(line, rtl));
                line = [] as Array<String>;
                lw = 0;
            }
            lw += (line.size() > 0 ? space : 0) + ww;
            line.add(w);
        }
        if (line.size() > 0) {
            lines.add(join(line, rtl));
        }
        return lines;
    }

    // The first line of `s` within `width`, with an ellipsis at its end if there is more.
    function fit(dc as Dc, s as String, font, width as Number) as String {
        var whole = wrap(dc, s, font, width);
        if (whole.size() <= 1) {
            return whole.size() == 1 ? whole[0] : "";
        }
        var lines = wrap(dc, s, font, width - dc.getTextWidthInPixels("…", font));
        return hasHeb(s) ? "…" + lines[0] : lines[0] + "…";
    }
}
