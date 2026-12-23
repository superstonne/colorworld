# 按 App 的做法给每个元素涂色：regions 每块随机一个孩子会选的亮色，外面白色，盖上 lines；角色再加一道红色波浪线
import random, math, sys
from pathlib import Path
from PIL import Image, ImageDraw
src = Path(r"E:\small-business\colorworld\content\worlds\forest\blender\export\paint")
out = Path("tex"); out.mkdir(exist_ok=True)
P = ["#ff8fa3","#5ac8fa","#ffd60a","#a259e6","#34c759","#ff9f0a","#ff3b30","#64d2ff","#bf5af2","#30d158","#ffcc00","#ff6482"]
# 有些东西用接近现实的颜色，孩子也常这样涂
fixed = {"sky":["#9fd8ff"],"grass1":["#5fd068","#8be36a"],"grass2":["#5fd068"],"grass3":["#7ad85b"],"river":["#4fc3f7","#29b6f6"],"pond":["#4dd0e1"],"sun":["#ffd60a","#ff9f0a"],"cloud1":["#ffffff"],"cloud2":["#fff4fb"],"cloud3":["#f0f8ff"],"sand":["#ffe0a3"],"path":["#ffcc80","#ff8fa3","#5ac8fa","#ffd60a"]}
actors = {"rabbit","cat","dog","bird","fish","duck","frog","butterfly"}
random.seed(7)
for d in sorted(src.iterdir()):
    reg = Image.open(d/"regions.png").convert("RGB")
    lines = Image.open(d/"lines.png").convert("RGBA")
    cols = [c for _, c in reg.getcolors(1<<20)]
    pal = fixed.get(d.name, P)
    lut = {}
    for c in cols:
        lut[c] = (255,255,255) if c == (0,0,0) else tuple(int(h[i:i+2],16) for h in [random.choice(pal)] for i in (1,3,5))
    px = reg.load(); w, h = reg.size
    img = Image.new("RGB", reg.size)
    ip = img.load()
    for y in range(h):
        for x in range(w):
            ip[x,y] = lut[px[x,y]]
    img = img.convert("RGBA")
    if d.name in actors:
        dr = ImageDraw.Draw(img)
        pts = [(w*(0.3+0.4*t/40), h*0.55 + math.sin(t/40*12)*h*0.04) for t in range(41)]
        dr.line(pts, fill=(255,59,48,255), width=14, joint="curve")
    img.alpha_composite(lines)
    img.convert("RGB").save(out/f"{d.name}.png")
    print(d.name, len(cols))
