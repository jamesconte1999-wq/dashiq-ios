#!/usr/bin/env python3
"""Draws driver-app offer cards with known answers, for the Vision tests that run on macOS.

These are reconstructions from written descriptions, not screenshots. Pins are placed by projecting real coordinates, so
the tests can check that the solved drop-off matches the true one. Real redacted screenshots should be added beside them.
"""
import json, math, pathlib, sys
from PIL import Image, ImageDraw, ImageFont

OUT = pathlib.Path(__file__).resolve().parent.parent / "Packages/DashCore/Tests/DashVisionTests/Fixtures"
W, H = 1179, 2556
FONTS = pathlib.Path("/usr/share/fonts/truetype")


def font(size, bold=False):
    for name in (["/tmp/fonts/Inter-Bold.ttf"] if bold else ["/tmp/fonts/Inter-Medium.ttf"]) + [str(FONTS / ("dejavu/DejaVuSans-Bold.ttf" if bold else "dejavu/DejaVuSans.ttf"))]:
        if pathlib.Path(name).exists():
            return ImageFont.truetype(name, size)
    sys.exit("No font found")


def offset(a, b):
    k = math.cos(math.radians((a[0] + b[0]) / 2))
    return (b[1] - a[1]) * 111320 * k, (b[0] - a[0]) * 111132


CHATSWOOD, KITCHEN, PIZZA, WOOLIES, SPICES = (-33.7969, 151.1832), (-33.8149, 151.1690), (-33.8226, 151.1968), (-33.81514, 151.16913), (-33.8142, 151.1700)
LABELS = {"Lane Cove": (-33.8147, 151.1690), "Artarmon": (-33.8090, 151.1850), "Chatswood": (-33.7970, 151.1830), "Naremburn": (-33.8170, 151.2010), "Greenwich": (-33.8300, 151.1860), "Riverview": (-33.8230, 151.1610)}
CARDS = [
    dict(file="doordash-single", me=CHATSWOOD, pickups=[KITCHEN], drops=[(-33.8060, 151.1560)], pay="A$10.25", stats="2 stops  •  4.2 km  •  18 min", rows=[("Lane Cove Chinese Kitchen", "105 Burns Bay Rd, Lane Cove")], timer=35,
         expect=dict(platform="DoorDash", pay=10.25, km=4.2, minutes=18, pickups=1, drops=1, merchants=["Lane Cove Chinese Kitchen"])),
    dict(file="doordash-far", me=CHATSWOOD, pickups=[PIZZA], drops=[(-33.8385, 151.2140)], pay="A$11.00", stats="2 stops  •  8.8 km  •  20 min", rows=[("I Love Pizza", "34 Willoughby Rd, Crows Nest")], timer=41,
         expect=dict(platform="DoorDash", pay=11, km=8.8, minutes=20, pickups=1, drops=1, merchants=["I Love Pizza"])),
    dict(file="doordash-shop", me=(-33.8080, 151.1720), pickups=[WOOLIES], drops=[(-33.8230, 151.1620), (-33.8190, 151.1780), (-33.8080, 151.1600)], pay="A$26.85", stats="4 stops  •  7 km  •  1 hr 14 min",
         tags=["Shop & Deliver", "Red Card required"], rows=[("Woolworths", "150 Pacific Hwy, Lane Cove")], foot="3 orders  •  15 items (21 units)", timer=28,
         expect=dict(platform="DoorDash", pay=26.85, km=7, minutes=74, pickups=1, drops=3, merchants=["Woolworths"], items=15, units=21)),
    dict(file="doordash-stack", me=(-33.8060, 151.1800), pickups=[SPICES, (-33.8147, 151.1712)], drops=[(-33.8270, 151.1780), (-33.8210, 151.1640)], pay="A$23.50", stats="4 stops  •  7.6 km  •  33 min",
         rows=[("Seven Spices Modern Indian\nRestaurant", "12 Longueville Rd, Lane Cove"), ("I Love Pizza", "34 Longueville Rd, Lane Cove")], timer=17,
         expect=dict(platform="DoorDash", pay=23.5, km=7.6, minutes=33, pickups=2, drops=2, merchants=["Seven Spices Modern Indian Restaurant", "I Love Pizza"])),
    dict(file="uber-batch", uber=True, me=(-33.8000, 151.1900), pickups=[(-33.8285, 151.2275)], drops=[(-33.8090, 151.2100)], pay="$21.66", stats="35 min (7.4 km) total", kind="Delivery (3)",
         rows=[("Rooster & Grill", "Ellalong Road & Lloyd Avenue,\nCremorne")], expect=dict(platform="Uber Eats", pay=21.66, km=7.4, minutes=35, pickups=1, merchants=["Rooster & Grill"])),
]


def draw(card):
    uber = card.get("uber", False)
    back, road, label = ((236, 238, 240), (255, 255, 255), (90, 96, 104)) if uber else ((29, 32, 38), (58, 63, 72), (150, 156, 166))
    im = Image.new("RGB", (W, H), back)
    d = ImageDraw.Draw(im)
    pts = [card["me"], *card["pickups"], *card["drops"]]
    mid = (sum(p[0] for p in pts) / len(pts), sum(p[1] for p in pts) / len(pts))
    off = [offset(mid, p) for p in pts]
    span = max(1, max(abs(e) for e, _ in off) * 2 / 0.72, max(abs(n) for _, n in off) * 2 / 0.80)
    px = lambda p: (W / 2 + offset(mid, p)[0] / span * W, 640 - offset(mid, p)[1] / span * W)
    for i in range(-6, 22):
        d.line([(i * 110 - 300, 0), (i * 110 + 260, 1330)], fill=road, width=7)
        d.line([(0, i * 96 + 30), (W, i * 96 - 130)], fill=road, width=7)
    for name, p in LABELS.items():
        x, y = px(p)
        if 60 < x < W - 220 and 160 < y < 1120:
            d.text((x - 60, y - 60), name, font=font(34), fill=label)
    line = [px(p) for p in pts]
    d.line(line, fill=(0, 0, 0) if uber else (255, 255, 255), width=11, joint="curve")
    for i, (x, y) in enumerate(line):
        if i == 0:
            d.ellipse([x - 26, y - 26, x + 26, y + 26], fill="white"); d.ellipse([x - 19, y - 19, x + 19, y + 19], fill=(38, 118, 246))
        elif uber and i <= len(card["pickups"]):
            d.ellipse([x - 40, y - 40, x + 40, y + 40], fill=(6, 150, 82)); d.rectangle([x - 8, y - 6, x + 8, y + 10], fill="white")
        elif uber:
            d.rectangle([x - 36, y - 36, x + 36, y + 36], fill="black"); d.rectangle([x - 6, y - 6, x + 6, y + 6], fill="white")
        else:
            d.ellipse([x - 41, y - 41, x + 41, y + 41], fill="white"); d.rectangle([x - 9, y - 11, x + 9, y + 11], fill=(30, 30, 30))
    d.text((90, 56), "6:41", font=font(46, True), fill="black" if uber else "white")
    panel, ink, soft = ((255, 255, 255), "black", (95, 95, 95)) if uber else ((25, 25, 25), "white", (178, 178, 178))
    d.rounded_rectangle([0, 1200, W, H + 80], 46, fill=panel)
    y = 1255
    if uber:
        d.text((70, y), card["kind"], font=font(46, True), fill=ink); d.text((430, y + 2), "Exclusive", font=font(42), fill=(0, 100, 200)); y += 92
    d.text((66, y), card["pay"], font=font(108, True), fill=ink); y += 142
    if uber:
        d.text((70, y), "Est. earnings for completed trip", font=font(42), fill=soft); y += 76
    d.text((70, y), card["stats"], font=font(46), fill=ink); y += 88
    for t in card.get("tags", []):
        d.text((70, y), t, font=font(44), fill=ink); y += 70
    for name, address in card["rows"]:
        for part in name.split("\n"):
            d.text((70, y), part, font=font(48, True), fill=ink); y += 60
        for part in address.split("\n"):
            d.text((70, y), part, font=font(40), fill=soft); y += 54
        y += 24
    if "foot" in card:
        d.text((70, y), card["foot"], font=font(44), fill=ink)
    d.rounded_rectangle([48, 2185, W - 48, 2325], 70 if not uber else 20, fill=(6, 150, 82) if uber else (235, 52, 16))
    d.text((W / 2, 2255), "Accept", font=font(54, True), fill="white", anchor="mm")
    if not uber:
        d.text((W - 130, 2255), str(card["timer"]), font=font(46, True), fill="white", anchor="mm")
        d.rounded_rectangle([48, 2350, W - 48, 2480], 65, fill=(0, 0, 0)); d.text((W / 2, 2415), "Decline", font=font(50, True), fill="white", anchor="mm")
    im.quantize(96, dither=Image.Dither.NONE).save(OUT / f"{card['file']}.png", optimize=True)
    return dict(file=card["file"], me=card["me"], pickups=card["pickups"], drops=card["drops"], timer=card.get("timer"), expect=card["expect"])


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "cards.json").write_text(json.dumps([draw(c) for c in CARDS], indent=1) + "\n")
    print(*(f"{p.name} {p.stat().st_size // 1024} KB" for p in sorted(OUT.iterdir())), sep="\n")
