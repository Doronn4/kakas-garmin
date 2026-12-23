"""Make a Connect IQ custom font (AngelCode BMFont text .fnt + .png) from a TTF.

Usage: python make_font.py <font.ttf> <pixel size> <out name> <out dir> [full|glance|digits] [weight]
full (default): Hebrew letters, ASCII and a few symbols.
glance: Hebrew letters, digits and punctuation only (smaller, but English would not show).
digits: 0-9 and the colon, for the home screen's big number. num is made with it, bold:
    python make_font.py Heebo[wght].ttf 104 num ../resources/fonts digits 700
    python make_font.py Heebo[wght].ttf 54 num ../resources-small/fonts digits 700
heb_g is made with full: python make_font.py Heebo[wght].ttf 28 heb_g ../resources/fonts full
"""
import sys
from PIL import Image, ImageDraw, ImageFont

ttf, size, name, out = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4]
kind = sys.argv[5] if len(sys.argv) > 5 else 'full'
chars = [chr(c) for c in range(0x20, 0x7F)] if kind == 'full' else list(' 0123456789:.,-()/"\'!?%')
chars += [chr(c) for c in range(0x05D0, 0x05EB)]          # א-ת including final forms
if kind == 'digits':
    chars = []
chars += list('0123456789:') if kind == 'digits' else ['\u05BE', '\u05F3', '\u05F4', '\u2013', '\u2014', '\u2022', '\u2026', '\u00B7']
font = ImageFont.truetype(ttf, size)
if len(sys.argv) > 6:
    font.set_variation_by_axes([int(sys.argv[6])])
ascent, descent = font.getmetrics()
line_h = ascent + descent

glyphs = []
for ch in chars:
    l, t, r, b = font.getbbox(ch, anchor='ls')  # relative to the baseline
    adv = round(font.getlength(ch))
    w, h = max(r - l, 0), max(b - t, 0)
    glyphs.append((ch, l, t, w, h, adv))

# Pack in rows.
W, pad = 512, 2
x = y = row_h = 0
places = []
for ch, l, t, w, h, adv in glyphs:
    if x + w + pad > W:
        x, y, row_h = 0, y + row_h + pad, 0
    places.append((x, y))
    x += w + pad
    row_h = max(row_h, h)
H = y + row_h + pad

# White on black, with no transparency: the resource compiler takes a pixel's brightness as its
# coverage. White pixels with the coverage in the alpha channel all came out solid, so
# antialias="true" did nothing and the letters had jagged edges.
img = Image.new('L', (W, H), 0)
draw = ImageDraw.Draw(img)
lines = []
for (ch, l, t, w, h, adv), (px, py) in zip(glyphs, places):
    if w and h:
        draw.text((px - l, py - t), ch, font=font, fill=255, anchor='ls')
    lines.append(
        f'char id={ord(ch)} x={px} y={py} width={w} height={h} xoffset={l} yoffset={ascent + t} xadvance={adv} page=0 chnl=15'
    )
img.save(f'{out}/{name}.png')
with open(f'{out}/{name}.fnt', 'w', encoding='utf-8') as f:
    f.write(f'info face="{name}" size={size} bold=0 italic=0 charset="" unicode=1 stretchH=100 smooth=1 aa=1 padding=0,0,0,0 spacing={pad},{pad}\n')
    f.write(f'common lineHeight={line_h} base={ascent} scaleW={W} scaleH={H} pages=1 packed=0\n')
    f.write(f'page id=0 file="{name}.png"\n')
    f.write(f'chars count={len(lines)}\n')
    f.write('\n'.join(lines) + '\n')
print(name, f'{W}x{H}', len(lines), 'glyphs, line height', line_h)
