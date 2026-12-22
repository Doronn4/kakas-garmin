"""Make the launcher icons, in every size the watches want, from tools/logo.png.

Usage: python make_icon.py   (from garmin/tools)
The logo on a white circle: the round screens cut the corners off a square in the glance list.
"""
from PIL import Image, ImageDraw, ImageFilter

SIZES = {'resources': 65, 'resources-venu2': 70, 'resources-vivoactive5': 56, 'resources-icon40': 40,
         'resources-icon54': 54, 'resources-icon60': 60, 'resources-icon61': 61}
logo = Image.open('logo.png').convert('RGB')

for folder, n in SIZES.items():
    tile = Image.new('RGB', (n, n), 'white')
    h = round(n * 0.77)
    w = round(h * logo.width / logo.height)
    small = logo.resize((w, h), Image.LANCZOS).filter(ImageFilter.UnsharpMask(0.6, 60, 0))
    tile.paste(small, ((n - w) // 2, (n - h) // 2))
    mask = Image.new('L', (n * 8, n * 8), 0)
    ImageDraw.Draw(mask).ellipse((0, 0, n * 8 - 1, n * 8 - 1), fill=255)
    tile.putalpha(mask.resize((n, n), Image.LANCZOS))
    tile.save(f'../{folder}/drawables/launcher_icon.png')
    print(folder, n)
