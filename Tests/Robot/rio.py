#!/usr/bin/env python3
"""The acceptance test: Rio de Janeiro at sunrise, with the statue of Christ on Corcovado.

Prints commands for GarabatoRobot, which carries them out in the real window by pressing the app's own
buttons and dragging the mouse. Everything here is something a child could do by hand, only quicker.

    python3 rio.py out.png [stage] > rio.jsonl
"""
import json
import math
import random
import sys

random.seed(20)
commands = []
now = {}


def do(**k):
    commands.append(k)


# ---------------------------------------------------------------- what a hand can do

def press(name):
    do(press=name)


def tool(t):
    if now.get("tool") != t:
        press("tool." + t)
        now["tool"] = t


def option(group, value):
    if now.get(group) != value:
        press(f"{group}.{value}")
        now[group] = value


def size(s):
    key = (now.get("tool"), now.get("brush") if now.get("tool") == "brush" else None, now.get("sticker"))
    if now.get("size", {}).get(key) != s:
        do(size=s)
        now.setdefault("size", {})[key] = s


def color(c):
    if now.get("color") != c:
        do(color=c)
        now["color"] = c


def second(c):
    if now.get("second") != c:
        do(color=c, right=True)
        now["second"] = c


def paint(points, c, s, brush="paint"):
    tool("brush")
    option("brush", brush)
    size(s)
    color(c)
    do(stroke=[[round(x, 2), round(y, 2)] for x, y in points])


def dab(x, y, c, s, brush="paint"):
    paint([(x, y)], c, s, brush)


def pixel(points, c, s):
    """The square pencil, for windows and other crisp little things."""
    tool("pencil")
    option("brush", "pixel")
    now["brush"] = None
    size(s)
    color(c)
    do(stroke=[[x, y] for x, y in points])


def shape(kind, x0, y0, x1, y1, c):
    tool("shapes")
    option("shape", kind)
    option("paint", "filled")
    color(c)
    do(stroke=[[x0, y0], [(x0 + x1) / 2, (y0 + y1) / 2], [x1, y1]])
    do(key="return")


def rect(x0, y0, x1, y1, c):
    shape("rectangle", x0, y0, x1, y1, c)


def oval(cx, cy, rx, ry, c):
    shape("ellipse", cx - rx, cy - ry, cx + rx, cy + ry, c)


def polygon(points, c):
    """Corner by corner, then Return to close it and Return again to keep it."""
    tool("shapes")
    option("shape", "polygon")
    option("paint", "filled")
    color(c)
    for x, y in points:
        do(click=[round(x, 2), round(y, 2)])
    do(key="return")
    do(key="return")


def blend(a, b, c1, c2):
    """Fill the area under `a` with a blend that runs from `a` to `b`."""
    tool("fill")
    option("fill", "blend")
    color(c1)
    second(c2)
    do(stroke=[list(a), [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2], list(b)])


def look_closer(x, y, times):
    """Click with the magnifying glass. The clicked spot stays where it is on screen."""
    tool("zoom")
    for _ in range(times):
        do(click=[x, y])


def see_all():
    press("status.fit")


# ---------------------------------------------------------------- a little geometry

def curve(points, step=10):
    """A smooth line through the points."""
    p = [points[0]] + list(points) + [points[-1]]
    out = []
    for i in range(1, len(p) - 2):
        a, b, c, d = p[i - 1], p[i], p[i + 1], p[i + 2]
        n = max(2, int(math.dist(b, c) / step))
        for k in range(n):
            t = k / n
            out.append(tuple(0.5 * (2 * b[j] + (c[j] - a[j]) * t + (2 * a[j] - 5 * b[j] + 4 * c[j] - d[j]) * t * t
                                    + (3 * b[j] - a[j] - 3 * c[j] + d[j]) * t ** 3) for j in (0, 1)))
    return out + [points[-1]]


def mix(a, b, t):
    v = [round(int(a[i:i + 2], 16) * (1 - t) + int(b[i:i + 2], 16) * t) for i in (1, 3, 5)]
    return "#%02X%02X%02X" % tuple(v)


# ---------------------------------------------------------------- the picture

SUN = (1010, 505)
HORIZON = 610


def sky():
    bands = [(0, 250, "#2C2C78", "#7E3F96"), (250, 440, "#7E3F96", "#EE6A6E"), (440, HORIZON, "#EE6A6E", "#FFD88C")]
    for (y0, y1, _, _), flat in zip(bands, ["#15247A", "#EE3598", "#FFBC80"]):
        rect(0, y0, 1920, y1, flat)
    rect(0, HORIZON, 1920, 1080, "#0A5796")
    for y0, y1, a, b in bands:
        blend((960, y0 + 1), (960, y1 - 1), a, b)
    blend((960, HORIZON + 1), (960, 800), "#FBC78F", "#2F6FA3")


def clouds():
    def cloud(x, y, w, c, rows):
        for i, (dx, dw) in enumerate(rows):
            s = 26 - 3 * i if i else 22
            paint([(x + dx * w, y - i * 15), (x + (dx + dw / 2) * w, y - i * 15), (x + (dx + dw) * w, y - i * 15)], c, s)
    cloud(20, 330, 250, "#D9709A", [(0, 1), (0.12, 0.6), (0.3, 0.22)])
    cloud(760, 395, 230, "#FF9C86", [(0, 1), (0.2, 0.55), (0.34, 0.2)])
    cloud(1180, 440, 190, "#FFB58E", [(0, 1), (0.25, 0.5)])
    cloud(1650, 350, 260, "#F58C8E", [(0, 1), (0.15, 0.6), (0.25, 0.25)])
    cloud(860, 150, 170, "#6E4AA0", [(0, 1), (0.2, 0.5)])
    cloud(40, 130, 180, "#5A459C", [(0, 1), (0.3, 0.45)])
    cloud(1500, 285, 150, "#C5609A", [(0, 1), (0.2, 0.55)])


def sun():
    dab(*SUN, "#FFC24A", 190, "glow")
    oval(SUN[0], SUN[1], 74, 74, "#FFF6CF")


def far_mountains():
    ridge = curve([(600, 612), (660, 585), (720, 560), (770, 566), (830, 588), (900, 580), (960, 592), (1040, 574), (1110, 588), (1190, 566), (1260, 580), (1360, 556),
                   (1460, 575), (1560, 566), (1660, 580), (1740, 552), (1830, 570), (1920, 548)], 14)
    polygon(ridge + [(1920, 614), (600, 614)], "#B2578A")
    blend((1870, 566), (1870, 612), "#B2618E", "#E99A92")
    ridge = curve([(0, 480), (60, 462), (130, 486), (200, 520), (260, 508), (330, 536), (420, 560), (520, 588), (602, 612)], 14)
    polygon(ridge + [(0, 613)], "#8A34DE")
    blend((60, 470), (60, 611), "#7C4488", "#D98494")


SUGARLOAF = curve([(1376, 716), (1390, 662), (1401, 604), (1412, 544), (1425, 484), (1444, 428), (1470, 382), (1506, 350), (1548, 340), (1588, 349),
                   (1622, 378), (1649, 424), (1671, 478), (1696, 536), (1727, 590), (1768, 636), (1814, 680), (1868, 716)], 9)
URCA = curve([(1090, 716), (1124, 680), (1160, 632), (1200, 594), (1246, 570), (1292, 562), (1336, 572), (1378, 600), (1414, 640), (1450, 686), (1480, 716)], 9)


def sugarloaf():
    polygon(SUGARLOAF, "#960F1E")
    blend((1540, 352), (1540, 712), "#6A4584", "#B0708C")
    # The far side lies in the shade.
    edge = curve([(1566, 342), (1574, 400), (1566, 460), (1590, 520), (1584, 590), (1614, 650), (1640, 716)], 9)
    polygon([p for p in SUGARLOAF if p[0] > 1566][:-1] + [(1862, 716)] + edge[::-1], "#15247A")
    blend((1610, 390), (1610, 712), "#51336F", "#8E597F")
    # Bare rock, brushed downwards: light where the sun reaches it.
    random.seed(4)
    for i, (dx, c, s) in enumerate([(9, "#F4AC8A", 9), (21, "#E08F88", 11), (36, "#C2768B", 10), (52, "#A5658A", 9)]):
        paint([(x + dx + i * 2, y + 7) for x, y in SUGARLOAF if 372 + i * 12 < y < 640 - i * 26 and x < 1500], c, s, "oil")
    for x, y, h, c in ((1530, 372, 120, "#7A4C88"), (1548, 420, 170, "#5E3D7A"), (1512, 440, 130, "#8A5688"), (1524, 560, 100, "#94608A"), (1480, 520, 120, "#B06F8C"),
                       (1606, 400, 110, "#46295F"), (1628, 470, 130, "#5C3B76"), (1652, 540, 100, "#46295F"), (1604, 560, 90, "#6B4780"), (1690, 610, 60, "#5C3B76")):
        paint(curve([(x, y), (x + 5, y + h * 0.5), (x + 13, y + h)]), c, 8, "oil")
    polygon(URCA, "#4A1482")
    blend((1290, 572), (1290, 712), "#67457F", "#9C6787")
    paint([(x + 7, y + 7) for x, y in URCA if 600 < y < 690 and x < 1240], "#E2917F", 7, "oil")
    # Woods around the foot of both.
    random.seed(9)
    for x in range(1100, 1856, 17):
        dab(x + random.uniform(-4, 4), 706 + random.uniform(-7, 5), random.choice(["#4B5270", "#3F4D68", "#5C5A78"]), random.uniform(20, 32))


def cable_car():
    a, b, c = (1132, 694), (1290, 562), (1530, 346)
    rect(1112, 688, 1150, 706, "#F6DCC8")
    rect(1112, 683, 1150, 689, "#E8202A")
    for p, q in ((a, b), (b, c)):
        paint(curve([p, ((p[0] + q[0]) / 2 + 6, (p[1] + q[1]) / 2 + 15), q]), "#3B2350", 2.4)
    x, y = 1417, 463
    paint([(x, y - 10), (x, y + 4)], "#3B2350", 2.4)
    shape("roundedRectangle", x - 17, y + 2, x + 17, y + 24, "#FFD000")
    rect(x - 12, y + 7, x - 2, y + 15, "#3B2350")
    rect(x + 2, y + 7, x + 12, y + 15, "#3B2350")
    rect(1518, 332, 1546, 348, "#3B2350")
    rect(1278, 550, 1304, 564, "#3B2350")


def water():
    random.seed(12)
    for i in range(30):                                       # the path of light under the sun
        t = i / 29
        y = 617 + t * t * 118
        half = 24 + 62 * t + random.uniform(-10, 14)
        x = SUN[0] + random.uniform(-14, 14) * (0.4 + t)
        paint([(x - half, y), (x, y), (x + half, y)], "#FFEFC0" if i % 3 else "#FFD596", 2.4 + 3.4 * t, "ink")
    for i in range(58):                                       # small waves
        y = random.uniform(622, 742)
        x = random.choice([random.uniform(0, 330), random.uniform(640, 900), random.uniform(1130, 1360), random.uniform(1560, 1900)])
        w = random.uniform(14, 44) * (0.5 + (y - 610) / 140)
        paint([(x, y), (x + w / 2, y - 1), (x + w, y)], "#F9D3A8" if y < 680 else "#9CC6D8", 2.2)


def boat(x, y, k, sail="#FFFFFF"):
    polygon([(x - 2 * k, y - 34 * k), (x - 2 * k, y - 4 * k), (x - 20 * k, y - 4 * k)], mix(sail, "#D98494", 0.25))
    polygon([(x + 1 * k, y - 40 * k), (x + 22 * k, y - 4 * k), (x + 1 * k, y - 4 * k)], sail)
    polygon([(x - 24 * k, y - 1 * k), (x + 26 * k, y - 1 * k), (x + 17 * k, y + 8 * k), (x - 16 * k, y + 8 * k)], "#5A2B5E")
    paint([(x - 18 * k, y + 12 * k), (x, y + 13 * k), (x + 20 * k, y + 12 * k)], "#FFE6C4", 2.4)


def boats():
    boat(800, 668, 0.85)
    boat(1152, 742, 1.15, "#FFF3D8")
    boat(900, 722, 1.1)
    boat(712, 702, 0.7, "#FFE1C9")


def beach():
    top = curve([(640, 742), (760, 768), (900, 792), (1060, 806), (1240, 806), (1420, 792), (1600, 768), (1760, 742), (1920, 716)], 16)
    paint([(x, y - 9) for x, y in top], "#8FC3D6", 5)
    paint([(x, y - 2) for x, y in top], "#F4FBFC", 9)
    polygon(top + [(1920, 760), (1760, 786), (1600, 812), (1420, 836), (1240, 850), (1060, 850), (900, 836), (760, 812), (640, 786)], "#FFE1C9")
    paint([(x, y + 26) for x, y in top], "#F3BE96", 7)


def city():
    """Three rows of houses, each painted colour by colour: walls, shaded sides, windows, lights."""

    def row(seed, x, end, base, widths, heights, walls, dark, window, pitch):
        r = random.Random(seed)
        houses = []
        while x < end:
            w, h = r.randint(*widths), r.randint(*heights)
            houses.append((x, w, h, r.randrange(len(walls)), x + w / 2 > SUN[0] - 40, r.random(), r.random()))
            x += w + r.choice([-3, 0, 2, 5])
        for n, wall in enumerate(walls):
            mine = [k for k in houses if k[3] == n]
            for x, w, h, _, _, _, _ in mine:
                rect(x, base - h, x + w, base, wall)
            shade = mix(wall, "#5A3A78", 0.34)
            for x, w, h, _, left, tank, _ in mine:
                side = max(5, round(w * 0.2))
                rect(*((x + w - side, base - h, x + w, base) if left else (x, base - h, x + side, base)), shade)
                if tank < 0.55:
                    rect(round(x + w * 0.35), base - h - round(h * 0.06) - 4, round(x + w * 0.62), base - h, shade)
        lights = []
        for x, w, h, _, left, _, aerial in houses:
            if aerial < 0.3:
                paint([(x + w * 0.5, base - h - 2), (x + w * 0.5, base - h - 14 - h * 0.09)], dark, 2)
        for x, w, h, _, left, _, _ in houses:
            side, (ww, wh) = max(5, round(w * 0.2)), window
            x0, x1 = (x + 5, x + w - side - 4) if left else (x + side + 5, x + w - 4)
            n = max(1, int((x1 - x0 + pitch[0] - ww) // pitch[0]))
            gap = (x1 - x0 - n * ww) / (n - 1) if n > 1 else 0
            y = base - h + 7
            while y + wh < base - 3:
                for i in range(n):
                    p = (round(x0 + i * (ww + gap)) + ww / 2, y + ww / 2, y + wh - ww / 2)
                    if r.random() < 0.3:
                        lights.append(p)
                    else:
                        pixel([(p[0], p[1]), (p[0], p[2])], dark, ww)
                y += pitch[1]
        for x, y0, y1 in lights:
            pixel([(x, y0), (x, y1)], "#FFE58F", window[0])

    polygon([(660, 852), (900, 850), (1240, 852), (1600, 826), (1920, 772), (1920, 1080), (700, 1080)], "#5B7A6A")
    row(1, 700, 1920, 868, (28, 50), (34, 92), ["#E4BDB9", "#DDA9AC", "#C99AB2", "#EBCDBF"], "#7A568C", (3, 4), (7, 9))
    trees(720, 1910, 866, 15, ["#5B7A6A", "#4E6C66"], "#8D9C78", 24)
    row(2, 690, 1920, 950, (44, 78), (66, 158), ["#F6DCC8", "#EDB9A4", "#DB9AA0", "#BB93B8", "#F9CDB0"], "#6A4884", (5, 6), (10, 13))
    trees(740, 1910, 952, 24, ["#3F7A58", "#2F6650"], "#7FA765", 34)
    row(3, 800, 1920, 1080, (80, 132), (90, 206), ["#FFF1DE", "#F9CDB0", "#F2B49C", "#D7A5B4", "#9F8FC4"], "#5B3D7A", (8, 10), (17, 21))


def trees(x0, x1, y, step, greens, light, s):
    x = x0
    while x < x1:
        k = s * random.uniform(0.7, 1.15)
        dab(x, y + random.uniform(-3, 4), random.choice(greens), k)
        dab(x + k * 0.14, y - k * 0.16, light, k * 0.42)
        x += step * random.uniform(0.7, 1.4)


CORCOVADO = curve([(0, 872), (70, 846), (140, 808), (210, 776), (275, 738), (330, 700), (378, 664), (416, 630), (446, 606)], 12)
CLIFF = curve([(600, 606), (638, 646), (662, 700), (676, 760), (692, 816), (728, 868), (786, 918), (862, 962), (958, 1002), (1064, 1040), (1150, 1080)], 12)
FACE = curve([(548, 610), (560, 650), (556, 706), (574, 762), (588, 820), (634, 872), (700, 914)], 12)


def edge_at(line, y):
    """Where a line is at height y."""
    return min(line, key=lambda p: abs(p[1] - y))[0]


def corcovado():
    polygon(CORCOVADO + CLIFF + [(0, 1080)], "#0A592C")
    blend((520, 612), (520, 1076), "#3C7354", "#0F3A35")
    # The bare rock face below the summit.
    polygon([p for p in CLIFF if p[1] < 900] + [(752, 896)] + FACE[::-1], "#7B4823")
    blend((640, 660), (690, 890), "#C79A98", "#6B5476")
    random.seed(3)
    for i in range(34):
        y = random.uniform(622, 850)
        x0, x1 = edge_at(FACE, y) + 10, edge_at(CLIFF, y) - 12
        t = random.random()
        x = x0 + (x1 - x0) * t
        tone = ["#7E6482", "#97788C", "#B98C94", "#E3B09C", "#F6CDAE"][min(4, int(t * 5))]
        paint(curve([(x, y), (x + 4, y + 20), (x + 13, y + 46)]), tone, 9, "oil")
    paint([(x - 5, y + 2) for x, y in CLIFF if y < 850], "#F9D3B4", 7, "oil")


def forest():
    random.seed(31)

    def top(x):
        """Height of the ground at x."""
        line = CORCOVADO + [(446, 606), (600, 606)] + CLIFF
        for (a, ya), (b, yb) in zip(line, line[1:]):
            if a <= x <= b and b > a:
                return ya + (yb - ya) * (x - a) / (b - a)
        return 1080

    crowns = []
    y = 618
    while y < 1100:
        k = 20 + (y - 600) * 0.085
        x = -10 + random.uniform(0, k)
        while x < 1130:
            ground = top(min(max(x, 0), 1149))
            rock = y < 902 and edge_at(FACE, y) - k * 0.42 < x < 800
            if y > ground - 2 and not rock and not (y < 622 and 430 < x < 606):
                crowns.append((x, y + random.uniform(-5, 5), k * random.uniform(0.85, 1.25), y - ground))
            x += k * random.uniform(0.62, 0.95)
        y += k * 0.52
    # Three belts, each with its own few greens: sunny at the top, dark at the bottom.
    belts = [(770, "#1D5443", ["#2B7A50", "#3A8854"], ["#76B45C", "#A9CC66"]),
             (910, "#134539", ["#1F6A4B", "#28744D"], ["#4E9A58", "#6FAF5C"]),
             (9999, "#0C332F", ["#165242", "#1B5C46"], ["#2F7D50", "#4A9456"])]
    for x, y, k, depth in crowns:
        shadow, greens, light = next(b[1:] for b in belts if y < b[0])
        lit = max(0.0, 1 - depth / 120)
        dab(x, y + k * 0.12, shadow, k * 1.12)
        dab(x, y, random.choice(greens), k)
        if random.random() < 0.35 + lit * 0.6:
            dab(x + k * 0.16, y - k * 0.2, light[1 if random.random() < lit else 0], k * 0.5)


def statue():
    ox, oy = 523, 506

    def at(points):
        return [(ox + x, oy + y) for x, y in points]

    def flip(points):
        return [(-x, y) for x, y in points][::-1]

    stone, light, shade, dark = "#EFE3D8", "#FFF9EC", "#CDB9C4", "#9C86A6"

    # Terrace and pedestal
    polygon(at([(-94, 104), (-84, 86), (84, 86), (94, 104)]), "#6A5876")
    polygon(at([(-49, 0), (49, 0), (53, 88), (-53, 88)]), "#8F7C98")
    polygon(at([(14, 0), (49, 0), (53, 88), (19, 88)]), "#C7A3A2")
    for x, tone in ((-56, "#A08CA6"), (14, "#D9B7B1")):
        (x0, y0), (x1, y1) = at([(x, 0), (56, 13)])
        rect(x0, y0, x1, y1, tone)
    paint(at([(-49, 15), (0, 15), (49, 15)]), "#6B587A", 2.5)

    # Robe with both arms stretched out, drawn as one outline
    right = curve([(20, -362), (46, -353), (100, -346), (152, -341)], 9) + curve([(153, -306), (128, -294), (96, -276), (68, -250), (54, -218), (48, -170), (47, -120), (50, -64), (55, -18), (57, 0)], 9)
    robe = right + flip(right)
    hand = curve([(150, -339), (164, -343), (176, -338), (192, -335), (199, -330), (192, -325), (174, -322), (160, -318), (150, -318)], 5)
    polygon(at(robe), stone)

    # The side away from the sun
    polygon(at(curve([(-20, -361), (-46, -352), (-100, -345), (-151, -340)], 9) + [(-151, -322)] + curve([(-151, -322), (-100, -326), (-58, -322), (-34, -300), (-26, -240), (-26, -160), (-28, -80), (-32, 0)], 9)
               + [(-57, 0), (-54, -20), (-49, -64), (-46, -120), (-47, -170), (-53, -218), (-67, -250), (-95, -276), (-127, -294), (-152, -306), (-152, -330)]), shade)

    # Folds: sleeves first, then the long robe
    for s, c in ((1, "#C9B2BC"), (-1, dark)):
        for a, b, e, w in (((52, -338), (66, -306), (78, -268), 4), ((78, -336), (94, -310), (108, -286), 4), ((106, -334), (122, -314), (134, -300), 3.4), ((132, -332), (142, -318), (150, -308), 3)):
            paint(at(curve([(s * a[0], a[1]), (s * b[0], b[1]), (s * e[0], e[1])], 6)), c, w, "ink")
    for x0, x1, x2, y0, c, w in ((-40, -36, -44, -205, dark, 5), (-26, -23, -29, -178, dark, 4.4), (-12, -10, -14, -190, "#B7A0B2", 4.4), (3, 3, 1, -172, "#B7A0B2", 4), (18, 16, 17, -196, "#C3ACB8", 4.4), (32, 29, 33, -170, "#C9B2BC", 4), (43, 40, 46, -200, "#C9B2BC", 3.4)):
        paint(at(curve([(x0, y0), (x1, y0 / 2), (x2, -3)], 9)), c, w)
    for x0, x1, x2, y0 in ((9, 8, 8, -186), (25, 22, 25, -186), (38, 35, 40, -186)):
        paint(at(curve([(x0, y0), (x1, y0 / 2), (x2, -4)], 9)), light, 4)
    # The mantle, falling from one shoulder across to the other side
    paint(at(curve([(-30, -346), (-20, -300), (2, -256), (34, -222), (50, -210)], 7)), "#A892AC", 5)
    paint(at(curve([(-10, -344), (0, -304), (20, -270), (46, -240)], 7)), "#C3ACB8", 4)
    paint(at(curve([(-22, -343), (-11, -300), (11, -262), (42, -230)], 7)), light, 4)

    # Light along the top of the arm and the side that faces the sun
    paint(at(curve([(24, -357), (60, -348), (110, -342), (150, -338)], 9)), light, 5)
    paint(at(curve([(53, -205), (46, -165), (45, -120), (48, -64), (53, -16)], 9)), light, 4)

    # Hands, neck, hair, face and beard are small, so take a closer look
    look_closer(340, 100, 3)
    do(shot="rio-closer")
    polygon(at(hand), stone)
    polygon(at(flip(hand)), shade)
    for s in (1, -1):                                         # fingers
        for x0, x1, y in ((178, 192, -332), (178, 190, -327)):
            paint(at([(s * x0, y), (s * x1, y + 0.5)]), "#B7A0B2" if s > 0 else dark, 1.4)
    polygon(at([(-11, -378), (11, -378), (16, -358), (0, -350), (-16, -358)]), shade)
    polygon(at(curve([(0, -416), (13, -412), (19, -400), (20, -384), (23, -366), (14, -360), (-14, -360), (-23, -366), (-20, -384), (-19, -400), (-13, -412), (0, -416)], 5)), "#BBA2AC")
    polygon(at(curve([(0, -407), (10, -403), (13, -392), (11, -378), (5, -366), (0, -361), (-5, -366), (-11, -378), (-13, -392), (-10, -403), (0, -407)], 4)), stone)
    polygon(at(curve([(0, -407), (-10, -403), (-13, -392), (-11, -378), (-5, -366), (0, -361), (-2, -380), (-1, -395), (0, -407)], 4)), "#D9C6CB")
    polygon(at(curve([(-11, -381), (-5, -377), (0, -379), (5, -377), (11, -381), (9, -368), (0, -355), (-9, -368), (-11, -381)], 4)), "#C4ADB4")
    paint(at([(-9.5, -391), (-6.3, -389.4), (-3.2, -391)]), "#8A7394", 1.7)      # eyes lowered, looking over the city
    paint(at([(3.2, -391), (6.3, -389.4), (9.5, -391)]), "#8A7394", 1.7)
    paint(at([(0, -390), (1, -384), (-1, -382)]), "#AE96A4", 1.6)
    paint(at([(-3.6, -374.6), (0, -373.6), (3.6, -374.6)]), "#9A8399", 1.4)
    paint(at(curve([(16, -404), (19, -388), (20, -370)], 5)), light, 3)
    see_all()


def visitors():
    paint([(434, 590), (523, 590), (612, 590)], "#4C3A5C", 2)
    for i, x in enumerate((446, 456, 473, 566, 577, 590, 603)):
        paint([(x, 589), (x, 583)], ["#E8202A", "#FFD000", "#1C98EE", "#FFFFFF", "#14A44A", "#EE3598", "#FFD000"][i], 5)
        dab(x, 578.5, ["#F3BE96", "#7B4823", "#D6935C"][i % 3], 4.6)


def glider():
    """A hang glider, a common sight over Rio."""
    polygon([(1196, 318), (1262, 286), (1246, 324)], "#FFD000")
    polygon([(1262, 286), (1338, 306), (1246, 324)], "#E8202A")
    polygon([(1262, 286), (1284, 316), (1246, 324)], "#FFFFFF")
    paint([(1262, 318), (1264, 336)], "#3B2350", 2)
    paint([(1250, 340), (1276, 337)], "#3B2350", 6)
    dab(1282, 335, "#F3BE96", 7)


def palm(x0, y0, x1, y1, k, seed):
    random.seed(seed)
    bend = (x1 - x0) * 0.75
    trunk = curve([(x0, y0), (x0 + bend * 0.15, y0 + (y1 - y0) * 0.35), (x0 + bend * 0.6, y0 + (y1 - y0) * 0.7), (x1, y1)], 8)
    for i, (x, y) in enumerate(trunk):
        t = i / len(trunk)
        if i % 2 == 0:
            paint([(x, y), trunk[min(i + 2, len(trunk) - 1)]], "#5B3A32" if i % 4 else "#6E4738", (30 - 14 * t) * k)
    paint([(x - 5 * k, y) for x, y in trunk], "#A8744E", 4 * k)
    for angle, reach in ((200, 1.0), (168, 1.06), (140, 0.95), (112, 0.86), (80, 0.84), (52, 0.95), (20, 1.05), (-12, 1.0), (-40, 0.8), (222, 0.8)):
        a = math.radians(angle)
        length = 185 * k * reach
        tip = (x1 + math.cos(a) * length, y1 - math.sin(a) * length * 0.62 + 62 * k * reach)
        middle = (x1 + math.cos(a) * length * 0.52, y1 - math.sin(a) * length * 0.72 - 16 * k)
        rib = curve([(x1, y1), middle, tip], 7 * k)
        dark = "#1B5E43" if angle % 3 else "#174F3C"
        for turn in (dark, "#2C7D50"):
            for i, (x, y) in enumerate(rib[2:], 2):
                if (i % 3 == 0) != (turn == "#2C7D50"):
                    continue
                t = i / len(rib)
                leaf = 52 * k * math.sin(math.pi * min(1, 0.18 + t * 0.86))
                lean = math.cos(a) * 16 * k
                paint([(x, y), (x + lean * 0.7, y + leaf * 0.5), (x + lean, y + leaf)], turn, 6 * k, "ink")
        paint(rib, "#58A85A", 4 * k)
    for dx, dy in ((-10, 8), (9, 10), (0, 17)):
        dab(x1 + dx * k, y1 + dy * k, "#46270F", 19 * k)
        dab(x1 + dx * k - 3 * k, y1 + dy * k - 4 * k, "#A8744E", 6 * k)


def palms():
    palm(1822, 1096, 1752, 838, 1.0, 5)


def birds():
    for x, y, k in ((812, 262, 1.0), (872, 226, 0.8), (930, 274, 0.7), (1330, 250, 0.75), (1392, 226, 0.6), (300, 236, 0.7), (756, 214, 0.55)):
        paint(curve([(x - 27 * k, y - 5 * k), (x - 13 * k, y - 13 * k), (x, y), (x + 13 * k, y - 13 * k), (x + 27 * k, y - 5 * k)], 4), "#43235E", 6 * k, "ink")


def title():
    tool("text")
    press("text.bold")
    color("#FFFFFF")
    size(124)
    do(click=[1040, 52])
    do(type="Rio de Janeiro")
    do(click=[1000, 230])


STAGES = [sky, sun, clouds, far_mountains, water, sugarloaf, cable_car, beach, boats, city, corcovado, forest, statue, visitors, glider, palms, birds, title]

if __name__ == "__main__":
    target = sys.argv[1] if len(sys.argv) > 1 else "/tmp/rio.png"
    only = int(sys.argv[2]) if len(sys.argv) > 2 else len(STAGES)
    do(expect={"page": [1920, 1080]})
    for s in STAGES[:only]:
        do(say=s.__name__)
        s()
    tool("brush")
    do(shot="rio-window")
    do(save=target)
    do(expect={"edited": False})
    print("\n".join(json.dumps(k) for k in commands))
