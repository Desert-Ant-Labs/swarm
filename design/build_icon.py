"""Generates the Swarm app icon layers (Icon Composer assets) and a flat preview SVG.
Run: python3 design/build_icon.py  (then rsvg-convert the preview)."""
import os
HERE = os.path.dirname(os.path.abspath(__file__))
ICON = os.path.join(HERE, "..", "Swarm", "Resources", "AppIcon.icon", "Assets")

# Official Desert Ant mark path, 40x38 plate units (brand/packages/web/assets/logo/mark-isolated.svg).
MARK = ("M17.9 7.5H22.1V30.5H17.9Z M22.1 16.72H26.3V21.15H22.1Z M13.7 16.72H17.9V21.15H13.7Z "
        "M26.3 12.43H30.5V16.85H26.3Z M9.5 12.43H13.7V16.85H9.5Z M26.3 21.15H30.5V25.57H26.3Z "
        "M9.5 21.15H13.7V25.57H9.5Z")
CREAM, GREEN, INK = "#FBFAF4", "#ADB49C", "#0E1113"

S = 16.0            # px per mark unit
CELL = 4.2          # mark cell width, reused for the chevron and cursor
MARK_W, MARK_H = 21.0, 23.0
ROW = MARK_H / 5    # chevron row height, so the chevron is exactly as tall as the mark
GAP = 5.0
CUR_GAP, CUR_H = 2.6, CELL
W = 3 * CELL + GAP + MARK_W
H = MARK_H + CUR_GAP + CUR_H
X0 = (1024 - W * S) / 2
Y0 = (1024 - H * S) / 2 + 8   # slight downward nudge; the cursor is light, the mark heavy

def u(x, y):  # unit -> px
    return X0 + x * S, Y0 + y * S

def svg(body):
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">{body}</svg>\n'

def chevron():
    rects = []
    for row, col in enumerate([0, 1, 2, 1, 0]):
        x, y = u(col * CELL, row * ROW)
        rects.append(f'<rect x="{x:.2f}" y="{y:.2f}" width="{CELL*S:.2f}" height="{ROW*S:.2f}"/>')
    return f'<g fill="{GREEN}">{"".join(rects)}</g>'

def mark(fill=CREAM):
    mx, my = u(3 * CELL + GAP - 9.5, -7.5)
    return f'<g fill="{fill}" transform="translate({mx:.2f} {my:.2f}) scale({S})"><path d="{MARK}"/></g>'

def cursor():
    x, y = u(3 * CELL + GAP, MARK_H + CUR_GAP)
    return f'<rect fill="{GREEN}" x="{x:.2f}" y="{y:.2f}" width="{MARK_W*S:.2f}" height="{CUR_H*S:.2f}"/>'

layers = {"Chevron.svg": chevron(), "Mark.svg": mark(), "Cursor.svg": cursor()}
os.makedirs(ICON, exist_ok=True)
for name, body in layers.items():
    for d in (ICON, HERE):
        with open(os.path.join(d, name if d == ICON else "layer-" + name), "w") as f:
            f.write(svg(body))

bg = (f'<defs><linearGradient id="bg" x1="0" y1="0" x2="0" y2="1">'
      f'<stop offset="0" stop-color="#1C2023"/><stop offset="1" stop-color="{INK}"/></linearGradient>'
      f'<clipPath id="sq"><rect width="1024" height="1024" rx="225"/></clipPath></defs>')
preview = bg + f'<g clip-path="url(#sq)"><rect width="1024" height="1024" fill="url(#bg)"/>' + "".join(layers.values()) + "</g>"
with open(os.path.join(HERE, "icon-preview.svg"), "w") as f:
    f.write(svg(preview))
