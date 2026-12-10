from PIL import Image
src = Image.open(r'assets/icon/mdview-source.png').convert('RGBA')
px = src.load()
w, h = src.size
# tile bbox by ink (opaque and non-near-white); ignores soft shadow and white page interior
minx, miny, maxx, maxy = w, h, 0, 0
for y in range(h):
    for x in range(w):
        r, g, b, a = px[x, y]
        if a > 120 and (r < 200 or g < 200 or b < 200):
            minx = min(minx, x)
            maxx = max(maxx, x)
            miny = min(miny, y)
            maxy = max(maxy, y)
print('tile ink bbox', minx, miny, maxx, maxy)
pad = 30
crop = src.crop((max(0, minx - pad), max(0, miny - pad), min(w, maxx + pad), min(h, maxy + pad)))
canvas = 1254
side = int(canvas * 0.92)  # generator wraps with inset 16% -> x0.68 -> ~63% effective
cw, ch = crop.size
sc = side / max(cw, ch)
nw, nh = int(cw * sc), int(ch * sc)
r = crop.resize((nw, nh), Image.LANCZOS)
out = Image.new('RGBA', (canvas, canvas), (0, 0, 0, 0))
out.alpha_composite(r, ((canvas - nw) // 2, (canvas - nh) // 2))
out.save(r'assets/icon/mdview-foreground.png')
print('ink content', nw, nh, '-> effective tile ~', round(nw / canvas * 0.68 * 100), '% of circle')
