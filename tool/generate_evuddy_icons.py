"""Generate EVUDDY launcher artwork at Android density sizes. Requires Pillow."""
from pathlib import Path
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[1]
RES = ROOT / 'android/app/src/main/res'
S = 1024


def artwork(adaptive=False, circle=False):
    image = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    draw = ImageDraw.Draw(image)
    if not adaptive:
        for y in range(S):
            t = y / S
            draw.line((0, y, S, y), fill=(int(21-12*t), int(91-48*t), int(56-25*t), 255))
        mask = Image.new('L', (S, S))
        md = ImageDraw.Draw(mask)
        if circle:
            md.ellipse((0, 0, S-1, S-1), fill=255)
        else:
            md.rounded_rectangle((0, 0, S-1, S-1), radius=220, fill=255)
        image.putalpha(mask)
        draw = ImageDraw.Draw(image)
    # The E and lightning mark stays inside Android's adaptive safe area.
    scale = 0.79 if adaptive else 1.0
    def points(coords):
        return [(int(512 + (x-512)*scale), int(512 + (y-512)*scale)) for x, y in coords]
    draw.polygon(points([(253,300),(530,300),(530,378),(341,378),(341,458),
                         (497,458),(497,535),(341,535),(341,625),(530,625),
                         (530,704),(253,704)]), fill='#D9FF62')
    draw.polygon(points([(663,300),(813,300),(675,472),(762,472),
                         (585,710),(634,539),(557,539)]), fill='#D9FF62')
    draw.polygon(points([(634,539),(701,539),(585,710)]), fill='#FF468A')
    return image


for density, size in [('mdpi',48),('hdpi',72),('xhdpi',96),('xxhdpi',144),('xxxhdpi',192)]:
    folder = RES / ('mipmap-' + density)
    folder.mkdir(parents=True, exist_ok=True)
    for filename, adaptive, circle in [('ic_launcher.png',False,False),
                                       ('ic_launcher_round.png',False,True),
                                       ('ic_launcher_foreground.png',True,False)]:
        artwork(adaptive, circle).resize((size,size), Image.Resampling.LANCZOS).save(folder / filename)
