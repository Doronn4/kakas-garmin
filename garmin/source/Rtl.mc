// Hebrew on the watch. The firmware lays text out with the Unicode bidi algorithm, but
// always in a left-to-right paragraph: Hebrew runs come out right to left, yet a leading
// time or bullet ("10:00", "•") stays at the left and trailing punctuation at the right.
// So lines are wrapped here in reading (logical) order, and each Hebrew line is wrapped
// in RIGHT-TO-LEFT MARKs (U+200F, drawn zero-width), which turns the whole line into one
// right-to-left run: the firmware then puts it in display order, brackets mirrored and
// numbers kept in order. English words in a Hebrew line would still be laid out left to
// right among the Hebrew, so such a line is cut into Hebrew and English runs and the runs
// are given in reverse order (see line()).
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

    function isLatin(c as Char) as Boolean {
        var n = c.toNumber();
        return (n >= 0x41 && n <= 0x5A) || (n >= 0x61 && n <= 0x7A);
    }

    // A Hebrew line (in reading order), ready for drawText.
    function line(s as String) as String {
        var m = (0x200F as Number).toChar().toString();
        var a = s.toCharArray();
        var n = a.size();
        // Most lines have no English: nothing to sort out, and this runs for every line.
        var latin = false;
        for (var i = 0; i < n && !latin; i++) {
            var u = a[i].toNumber();
            latin = (u >= 0x41 && u <= 0x5A) || (u >= 0x61 && u <= 0x7A);
        }
        if (!latin) {
            return m + s + m;
        }
        // 1: English, 0: Hebrew, -1: neither yet. Digits after English go with it.
        var t = new [n] as Array<Number>;
        var last = 0;
        for (var i = 0; i < n; i++) {
            var c = a[i].toNumber();
            if (isHeb(a[i])) {
                t[i] = 0;
                last = 0;
            } else if (isLatin(a[i])) {
                t[i] = 1;
                last = 1;
            } else if (c >= 0x30 && c <= 0x39 && last == 1) {
                t[i] = 1;
            } else {
                t[i] = -1;
            }
        }
        // Spaces and signs between English stay English; elsewhere they are Hebrew's.
        for (var i = 0; i < n; i++) {
            if (t[i] == -1) {
                var j = i;
                while (j < n && t[j] == -1) {
                    j++;
                }
                var k = (i > 0 && t[i - 1] == 1 && j < n && t[j] == 1) ? 1 : 0;
                for (var x = i; x < j; x++) {
                    t[x] = k;
                }
                i = j - 1;
            }
        }
        // The firmware lays runs out left to right: give them last first, Hebrew marked.
        var out = "";
        var end = n;
        for (var i = n - 1; i >= 0; i--) {
            if (i == 0 || t[i - 1] != t[i]) {
                var run = s.substring(i, end);
                out += t[i] == 1 ? run : m + run + m;
                end = i;
            }
        }
        return out;
    }

    // A NO-BREAK SPACE (U+00A0) keeps two words on one line ("עד 16:30"); it is drawn as
    // a space, as the fonts have no glyph for it.
    function unglue(w as String) as String {
        if (w.find((0xA0 as Number).toChar().toString()) == null) {
            return w;
        }
        var a = w.toCharArray();
        var out = "";
        for (var i = 0; i < a.size(); i++) {
            out += a[i].toNumber() == 0xA0 ? " " : a[i].toString();
        }
        return out;
    }

    function words(s as String) as Array<String> {
        var a = s.toCharArray();
        var res = [] as Array<String>;
        var from = 0;
        for (var i = 0; i <= a.size(); i++) {
            if (i == a.size() || a[i] == ' ' || a[i] == '\n') {
                if (i > from) {
                    res.add(s.substring(from, i) as String);
                }
                from = i + 1;
            }
        }
        return res;
    }

    // `s` wrapped to `width` pixels, ready to draw (Hebrew lines in display order).
    function wrap(dc as Dc, s as String, font, width as Number) as Array<String> {
        var lines = split(dc, s, font, width, 0);
        if (hasHeb(s)) {
            for (var i = 0; i < lines.size(); i++) {
                lines[i] = line(lines[i]);
            }
        }
        return lines;
    }

    // `s` wrapped to `width` pixels, in reading order: its first `max` lines (0: all).
    function split(dc as Dc, s as String, font, width as Number, max as Number) as Array<String> {
        var ws = words(s);
        var space = dc.getTextWidthInPixels(" ", font);
        var lines = [] as Array<String>;
        var cur = "";
        var lw = 0;
        for (var i = 0; i < ws.size(); i++) {
            if (max > 0 && lines.size() >= max) {
                return lines;
            }
            var w = unglue(ws[i]);
            var ww = dc.getTextWidthInPixels(w, font);
            if (ww > width) {
                // A word wider than the column (a code, a long name): break it where it must.
                if (cur.length() > 0) {
                    lines.add(cur);
                }
                cur = "";
                var a = w.toCharArray();
                for (var k = 0; k < a.size(); k++) {
                    if (cur.length() > 0 && dc.getTextWidthInPixels(cur + a[k], font) > width) {
                        lines.add(cur);
                        if (max > 0 && lines.size() >= max) {
                            return lines;
                        }
                        cur = "";
                    }
                    cur += a[k];
                }
                lw = dc.getTextWidthInPixels(cur, font);
                continue;
            }
            if (cur.length() > 0 && lw + space + ww > width) {
                lines.add(cur);
                cur = "";
                lw = 0;
            }
            lw += (cur.length() > 0 ? space : 0) + ww;
            cur += (cur.length() > 0 ? " " : "") + w;
        }
        if (cur.length() > 0 && (max == 0 || lines.size() < max)) {
            lines.add(cur);
        }
        return lines;
    }

    // The first line of `s` within `width`, with an ellipsis at its end if there is more.
    function fit(dc as Dc, s as String, font, width as Number) as String {
        var two = split(dc, s, font, width, 2);
        if (two.size() <= 1) {
            return two.size() == 1 ? (hasHeb(two[0]) ? line(two[0]) : two[0]) : "";
        }
        return cut(dc, s, font, width);
    }

    // `s` on at most `max` lines, ready to draw; an ellipsis ends the last if there is more.
    function few(dc as Dc, s as String, font, width as Number, max as Number) as Array<String> {
        var lines = split(dc, s, font, width, max + 1);
        var heb = hasHeb(s);
        var out = [] as Array<String>;
        for (var i = 0; i < lines.size() && i < max; i++) {
            if (i == max - 1 && lines.size() > max) {
                out.add(cut(dc, lines[i] + " " + lines[i + 1], font, width));
            } else {
                out.add(heb ? line(lines[i]) : lines[i]);
            }
        }
        return out;
    }

    // The first line of `s` within `width`, always with an ellipsis at its end.
    function cut(dc as Dc, s as String, font, width as Number) as String {
        var first = split(dc, s, font, width - dc.getTextWidthInPixels("…", font), 1)[0];
        var heb = hasHeb(s);
        // Not "a · b · …": drop a separator left at the end.
        if (first.length() > 2 && first.substring(first.length() - 2, first.length()).equals(" ·")) {
            first = first.substring(0, first.length() - 2);
        }
        // In reading order, so the ellipsis ends the line (at its left in Hebrew).
        return heb ? line(first + "…") : first + "…";
    }
}
