"""Preview the watch screens without the Garmin SDK: draws the page, the pairing screen and
the glance at the Forerunner 965's size (454x454), with the app's bitmap fonts, the wrapping
of source/Rtl.mc and the layout of source/MainView.mc. It puts Hebrew in display order itself;
on the watch the firmware does that (see source/Rtl.mc). It does not model the round edge
that hides the right end of the glance. A check of text order and layout only; the
simulator in the SDK is the real test.

Usage: python preview.py <summary.json> <out dir> [HH:MM]
"""
import json
import sys
from PIL import Image, ImageDraw

FONTS = 'resources/fonts'
ACCENT, NOW, WARN = (0x4F, 0xA3, 0xFF), (0x5B, 0xD6, 0x7A), (0xFF, 0x8A, 0x65)
WHITE, LT, DK = (255, 255, 255), (0xAA, 0xAA, 0xAA), (0x55, 0x55, 0x55)
COLUMN, TIME_W, SIZE = 300, 82, 454
TOP, BOTTOM = 56, 398


class Font:
    def __init__(self, name):
        self.img = Image.open(f'{FONTS}/{name}.png').convert('RGBA')
        self.chars = {}
        for line in open(f'{FONTS}/{name}.fnt', encoding='utf-8'):
            if line.startswith('common '):
                kv = dict(p.split('=') for p in line.split()[1:])
                self.line_h, self.base = int(kv['lineHeight']), int(kv['base'])
            if line.startswith('char '):
                kv = dict(p.split('=') for p in line.split()[1:])
                self.chars[chr(int(kv['id']))] = {k: int(v) for k, v in kv.items() if k != 'id'}

    def width(self, s):
        return sum(self.chars.get(c, {'xadvance': 0})['xadvance'] for c in s)

    def draw(self, canvas, x, y_center, s, color, just):
        w = self.width(s)
        x = x - w if just == 'right' else (x - w // 2 if just == 'center' else x)
        top = y_center - self.line_h // 2
        for c in s:
            g = self.chars.get(c)
            if not g:
                continue
            if g['width'] and g['height']:
                glyph = self.img.crop((g['x'], g['y'], g['x'] + g['width'], g['y'] + g['height']))
                tint = Image.new('RGBA', glyph.size, color + (255,))
                tint.putalpha(glyph.getchannel('A'))
                canvas.alpha_composite(tint, (x + g['xoffset'], top + g['yoffset']))
            x += g['xadvance']


# ---- the same rules as source/Rtl.mc ----
def is_heb(c): return 0x0590 <= ord(c) <= 0x05FF
def is_ltr(c): n = ord(c); return 48 <= n <= 58 or 65 <= n <= 90 or 97 <= n <= 122 or n in (46, 47, 37)
def has_heb(s): return any(is_heb(c) for c in s)
MIRROR = {'(': ')', ')': '(', '[': ']', ']': '[', '<': '>', '>': '<'}


def visual_word(w):
    out, i = [], len(w) - 1
    while i >= 0:
        if is_ltr(w[i]):
            j = i
            while j >= 0 and is_ltr(w[j]):
                j -= 1
            out.extend(w[j + 1:i + 1])
            i = j
        else:
            out.append(MIRROR.get(w[i], w[i]))
            i -= 1
    return ''.join(out)


def wrap(s, font, width):
    words, rtl = s.replace('\n', ' ').split(), has_heb(s)
    space, lines, line, lw = font.width(' '), [], [], 0
    for w in words:
        w = visual_word(w) if rtl else w
        ww = font.width(w)
        if line and lw + space + ww > width:
            lines.append(' '.join(reversed(line) if rtl else line))
            line, lw = [], 0
        lw += (space if line else 0) + ww
        line.append(w)
    if line:
        lines.append(' '.join(reversed(line) if rtl else line))
    return lines


def fit(s, font, width):
    whole = wrap(s, font, width)
    if len(whole) <= 1:
        return whole[0] if whole else ''
    first = wrap(s, font, width - font.width('…'))[0]
    return '…' + first if has_heb(s) else first + '…'


def minutes(s):
    return int(s[:2]) * 60 + int(s[3:5]) if isinstance(s, str) and len(s) >= 5 else -1


def screen():
    img = Image.new('RGBA', (SIZE, SIZE), (30, 30, 30, 255))
    mask = Image.new('L', (SIZE, SIZE), 0)
    ImageDraw.Draw(mask).ellipse((0, 0, SIZE - 1, SIZE - 1), fill=255)
    black = Image.new('RGBA', (SIZE, SIZE), (0, 0, 0, 255))
    img.paste(black, (0, 0), mask)
    return img, mask


def page(summary, now, offset, S, L):
    rows = []  # (text, font, colour, just, height, inset, side text)
    add = lambda t, f, c, j: rows.extend([(l, f, c, j, 50 if f is L else 38, 0, None) for l in wrap(t, f, COLUMN)])
    gap = lambda: rows.append(('', S, WHITE, 'center', 14, 0, None))

    def events(ev, today):
        if not ev:
            add('אין אירועים', S, LT, 'right')
        for e in ev:
            s, en = minutes(e[0]), minutes(e[1])
            c, past = WHITE, False
            if today and en >= 0 and en <= now:
                c, past = DK, True
            elif today and 0 <= s <= now and (en < 0 or now < en):
                c = NOW
            for j, l in enumerate(wrap(e[2], S, COLUMN - TIME_W)):
                rows.append((l, S, c, 'right', 38, TIME_W, e[0] if j == 0 else None))
            more = ('עד ' + e[1]) if e[1] else ''
            if len(e) > 3 and e[3]:
                more += (' · ' if more else '') + e[3]
            for l in wrap(more, S, COLUMN - TIME_W) if more else []:
                rows.append((l, S, DK if past else LT, 'right', 34, TIME_W, None))

    add('קקסיה', L, ACCENT, 'center')
    add('עודכן ' + summary['upd'], S, LT, 'center')
    gap(); add('היום', L, ACCENT, 'right'); events(summary['ev'], True)
    gap(); add('לטיפול', L, ACCENT, 'right')
    if summary['inq']: add(f"פניות שלא נקראו: {summary['inq']}", S, WHITE, 'right')
    if summary['lt']:
        add(f"משימות לוגיסטיקה: {summary['lt']}", S, WHITE, 'right')
        for t in summary['ltl']: add('• ' + ' '.join(p for p in t if p), S, LT, 'right')
    if summary['pl']:
        add(f"סקרים פתוחים: {summary['pl']}", S, WHITE, 'right')
        for p in summary.get('pll', []): add('• ' + p, S, LT, 'right')
    if summary.get('fm'):
        add(f"טפסים למילוי: {summary['fm']}", S, WHITE, 'right')
        for f in summary.get('fml', []): add('• ' + f, S, LT, 'right')
    if 'ev2' in summary:
        gap(); add('מחר', L, ACCENT, 'right'); events(summary['ev2'], False)
    if summary.get('msg'):
        gap(); add('הודעות', L, ACCENT, 'right')
        for m in summary['msg']:
            if m[0]: add(m[0], S, ACCENT, 'right')
            add(m[1], S, WHITE, 'right'); gap()
    add('START לרענון', S, DK, 'center')

    img, mask = screen()
    cx, right, y = SIZE // 2, SIZE // 2 + COLUMN // 2, TOP - offset
    for text, f, c, j, h, inset, side in rows:
        if y >= TOP - 1 and y + h <= BOTTOM + 1:
            f.draw(img, cx if j == 'center' else right - inset, y + h // 2, text, c, j)
            if side:
                f.draw(img, right, y + h // 2, side, c, 'right')
        y += h
    if offset < sum(r[4] for r in rows) - (BOTTOM - TOP):
        ImageDraw.Draw(img).rectangle((cx - 20, BOTTOM + 10, cx + 20, BOTTOM + 13), fill=DK)
    img.putalpha(mask)
    return img


def pairing(S, L, XL):
    img, mask = screen()
    cx = SIZE // 2
    L.draw(img, cx, 80, fit('חיבור לקקסיה', L, 300), ACCENT, 'center')
    S.draw(img, cx, 140, fit('בטלפון, היכנסו אל', S, 340), WHITE, 'center')
    S.draw(img, cx, 182, 'kakas-mcp.', WHITE, 'center')
    S.draw(img, cx, 220, 'phototakeoutfix.workers.dev/w', WHITE, 'center')
    S.draw(img, cx, 266, fit('והקלידו את הקוד:', S, 340), WHITE, 'center')
    XL.draw(img, cx, 332, '4831-9204', ACCENT, 'center')
    S.draw(img, cx, 396, fit('+ קוד חיבור מהסימנייה', S, 300), LT, 'center')
    img.putalpha(mask)
    return img


def glance(summary, now, G):
    # The glance area of a round 454 screen, about 300x90, drawn right-aligned.
    w, h = 300, 90
    img = Image.new('RGBA', (w + 40, h + 20), (0, 0, 0, 255))
    nxt = 'אין עוד אירועים היום'
    for e in summary['ev']:
        s, en = minutes(e[0]), minutes(e[1])
        if 0 <= s <= now < en:
            nxt = 'עכשיו: ' + e[2]; break
        if s > now:
            nxt = e[0] + ' ' + e[2]; break
    parts = [f'פניות {summary["inq"]}'] * bool(summary['inq']) + [f'משימות {summary["lt"]}'] * bool(summary['lt']) \
        + [f'סקרים {summary["pl"]}'] * bool(summary['pl']) + [f'טפסים {summary.get("fm", 0)}'] * bool(summary.get('fm'))
    G.draw(img, 20 + w, 10 + h * 3 // 10, fit(nxt, G, w), WHITE, 'right')
    G.draw(img, 20 + w, 10 + h * 3 // 4, fit(' · '.join(parts) or 'אין משהו פתוח', G, w), LT, 'right')
    return img


if __name__ == '__main__':
    summary = json.load(open(sys.argv[1], encoding='utf-8'))
    out = sys.argv[2]
    now = minutes(sys.argv[3]) if len(sys.argv) > 3 else 10 * 60 + 30
    S, L, XL, G = Font('heb_s'), Font('heb_l'), Font('heb_xl'), Font('heb_g')
    shots = [page(summary, now, 0, S, L), page(summary, now, 228, S, L), page(summary, now, 456, S, L), page(summary, now, 684, S, L), pairing(S, L, XL)]
    sheet = Image.new('RGBA', (SIZE * len(shots) + 20 * (len(shots) + 1), SIZE + 40 + 130), (245, 245, 245, 255))
    for i, s in enumerate(shots):
        sheet.alpha_composite(s, (20 + i * (SIZE + 20), 20))
    sheet.alpha_composite(glance(summary, now, G), (20, SIZE + 40))
    sheet.convert('RGB').save(f'{out}/preview.png')
    print('wrote', f'{out}/preview.png')
