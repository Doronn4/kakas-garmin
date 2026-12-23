"""Make the store's images from the pictures of the app that are already in the repo.

Usage: python make_store_images.py   (from garmin/tools)
Reads ../preview-screens.png (the Forerunner 265 simulator, made-up data) and logo.png, and writes
../store/: cover-500.png, icon-128.png, icon-128-64.png, hero-1440x720.png and the five screens. After a change to the
screens, make a new preview-screens.png in the same layout and run this again. The Release workflow
sends whatever changed to the store.
"""
from PIL import Image, ImageDraw

NAVY = (23, 57, 100)
BEZEL = (12, 32, 60)
SCREEN = 416  # the Forerunner 265's own size
CENTERS_X, CENTERS_Y = (252, 712, 1172, 1632), (252, 800)
# Name in store/, column, row. The store takes five.
SCREENS = [('screen-1-home', 1, 0), ('screen-2-schedule', 2, 0), ('screen-3-timeline', 3, 0),
           ('screen-4-open-items', 2, 1), ('screen-5-messages', 3, 1)]


def disc(n):
    big = Image.new('L', (n * 4, n * 4), 0)
    ImageDraw.Draw(big).ellipse((0, 0, n * 4 - 1, n * 4 - 1), fill=255)
    return big.resize((n, n), Image.LANCZOS)


sheet = Image.open('../preview-screens.png').convert('RGB')
shots = {}
for name, col, row in SCREENS:
    x, y = CENTERS_X[col] - SCREEN // 2, CENTERS_Y[row] - SCREEN // 2
    shot = Image.new('RGB', (SCREEN, SCREEN), 'black')
    shot.paste(sheet.crop((x, y, x + SCREEN, y + SCREEN)), (0, 0), disc(SCREEN))
    shot.save(f'../store/{name}.png', optimize=True)
    shots[name] = shot

# The logo on a white circle, as in the launcher icon. The store shows the app's name next to it.
logo = Image.open('logo.png').convert('RGB')


def icon(n):
    tile = Image.new('RGB', (n, n), NAVY)
    d = round(n * 0.84)
    at = (n - d) // 2
    tile.paste('white', (at, at, at + d, at + d), disc(d))
    h = round(d * 0.76)
    w = round(h * logo.width / logo.height)
    tile.paste(logo.resize((w, h), Image.LANCZOS), ((n - w) // 2, (n - h) // 2))
    return tile


icon(500).save('../store/cover-500.png', optimize=True)
icon(128).save('../store/icon-128.png', optimize=True)
# The older watches show 64 colours. The store wants a file that differs from the other icon.
levels = icon(128).point([round(v / 85) * 85 for v in range(256)] * 3)
levels.quantize(64, dither=Image.Dither.NONE).save('../store/icon-128-64.png', optimize=True)

# The banner: new watches on the left. The words on the right stay as they are in the file.
hero = Image.open('../store/hero-1440x720.png').convert('RGB')
hero.paste(NAVY, (0, 0, 950, 720))
for name, size, x, y in [('screen-3-timeline', 320, 195, 400), ('screen-2-schedule', 320, 765, 400), ('screen-1-home', SCREEN, 480, 360)]:
    d = size + 32
    hero.paste(BEZEL, (x - d // 2, y - d // 2, x - d // 2 + d, y - d // 2 + d), disc(d))
    hero.paste(shots[name].resize((size, size), Image.LANCZOS), (x - size // 2, y - size // 2), disc(size))
hero.save('../store/hero-1440x720.png', optimize=True)
