"""Repair the Nerd-patched Berkeley Mono TTFs for CoreText.

The fontforge OTF->TTF conversion before patching left every original glyph shifted
right by its own left side bearing (r starts at x=352 instead of 176). Ghostty snaps
glyphs to its cell grid so it never shows; CoreText and SwiftUI place them as drawn,
which knocks letters out of their columns. This moves each glyph back to where the
original OTF has it. Patched-in Nerd icons have no original and are left alone.

usage: python fix_font.py <patched.ttf> <original.otf> <out.ttf>
"""
import sys
from fontTools.ttLib import TTFont
from fontTools.pens.boundsPen import BoundsPen

patched_path, original_path, out_path = sys.argv[1:4]
patched, original = TTFont(patched_path), TTFont(original_path)
pg, og = patched.getGlyphSet(), original.getGlyphSet()
pcmap, ocmap = patched.getBestCmap(), original.getBestCmap()
glyf, hmtx = patched["glyf"], patched["hmtx"]

def bounds(gs, name):
    pen = BoundsPen(gs)
    gs[name].draw(pen)
    return pen.bounds

fixed, done = 0, set()
for cp, oname in ocmap.items():
    pname = pcmap.get(cp)
    if not pname or pname in done:
        continue
    done.add(pname)
    pb, ob = bounds(pg, pname), bounds(og, oname)
    if not pb or not ob:
        continue
    dx = round(pb[0] - ob[0])
    if dx == 0 or abs((pb[2] - pb[0]) - (ob[2] - ob[0])) > 2:
        continue
    g = glyf[pname]
    if g.isComposite():
        for c in g.components:
            c.x -= dx
    else:
        coords = g.getCoordinates(glyf)[0]
        coords.translate((-dx, 0))
    g.recalcBounds(glyf)
    adv, _ = hmtx[pname]
    hmtx[pname] = (adv, g.xMin if hasattr(g, "xMin") else 0)
    fixed += 1

patched.save(out_path)
print(f"{out_path.split('/')[-1]}: moved {fixed} glyphs")
