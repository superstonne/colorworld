"""渲染「我的小岛」的图：blender -b --python mine.py -- out.png [采样数]
岛、草、石头、云、光和镜头用 render.py 里现成的那几段，上面换成一间积木盖的小房子。"""
import os, sys
A = sys.argv[sys.argv.index('--') + 1:]
src = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'render.py'), encoding='utf-8').read()
cut = lambda a, b: src[src.index(a):src.index(b) if b else None]
head = cut('import bpy', "KID={").replace("Z=np.load(A[0]); META=json.loads(str(Z['meta'])); N=int(A[2]) if len(A)>2 else 64", "N=int(A[1]) if len(A)>1 else 64")
exec(head)
exec(cut('# ---- 岛', '# ---- 大树'))

def solid(name, v, f, h, bevel=.045):
    o = mesh(name, v, f, [mat(h, .45, 0, .1)], None, False)
    b = o.modifiers.new('b', 'BEVEL'); b.width = bevel; b.segments = 4
    return o

U = .92      # 一块积木多大
def at(x, y, z): return ((x - 1.35) * U, (y - .9) * U, .12 + z * U)
def box(x, y, z, sx, sy, sz, h, bevel=.045):
    p = [at(x + i * sx, y + j * sy, z + k * sz) for k in (0, 1) for j in (0, 1) for i in (0, 1)]
    return solid('box', p, [(0, 2, 3, 1), (4, 5, 7, 6), (0, 1, 5, 4), (2, 6, 7, 3), (0, 4, 6, 2), (1, 3, 7, 5)], h, bevel)

red, blue, yellow, green, pink, white = '#ff6b5e', '#58b6ff', '#ffd23c', '#7fd45a', '#ff9fc4', '#fff8ea'
walls = [[red, None, yellow], [yellow, None, blue]]
for z in (0, 1):
    for y in (0, 1):
        for x in (0, 1, 2):
            if y == 0 and x == 1 and z == 0: continue
            if y == 0 and x != 1 and z == 1:      # 窗：框和发光的玻璃
                box(x, y, z, 1, 1, 1, white); box(x + .17, y - .02, z + .17, .66, .1, .66, '#ffc94a', .02)
                box(x + .46, y - .05, z + .17, .08, .1, .66, white, .01); box(x + .17, y - .05, z + .46, .66, .1, .08, white, .01)
                continue
            box(x, y, z, 1, 1, 1, [red, yellow, blue, green, pink][(x * 2 + y + z * 3) % 5])
box(1, .5, 0, 1, .4, 1, '#ffb52e'); box(1.08, .02, 0, .84, .14, .94, '#b06a3a', .03); ico(at(1.76, -.02, .48), .05, mat(yellow, .3), 3)
# 尖屋顶
r = [at(-.22, -.22, 2), at(3.22, -.22, 2), at(3.22, 2.22, 2), at(-.22, 2.22, 2), at(-.22, -.22, 2.16), at(3.22, -.22, 2.16), at(3.22, 2.22, 2.16), at(-.22, 2.22, 2.16), at(.95, 1, 3.15), at(2.05, 1, 3.15)]
solid('roof', r, [(0, 3, 2, 1), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7), (4, 5, 9, 8), (5, 6, 9), (6, 7, 8, 9), (7, 4, 8)], '#8f7bff', .07)
# 旁边的楼梯，走上去是一块平台
for i in range(4): box(-1.55 + i * .3, .15, 0, .3, .9, .22 * (i + 1), [pink, yellow, green, blue][i], .03)
# 栅栏
for x in (2.35, 2.75, 3.15, 3.55): box(x, -1.05, 0, .16, .12, .6, white, .03)
box(2.3, -1.0, .22, 1.45, .06, .12, white, .02)
# 一棵积木小树，两块还没放好的积木
box(3.55, .35, 0, .3, .3, .6, '#c98348'); box(3.28, .08, .55, .84, .84, .72, green, .12); box(3.42, .22, 1.2, .56, .56, .5, '#a6e046', .1)
o = box(-.35, -1.35, 0, .62, .62, .62, yellow); o = box(.42, -1.5, 0, .55, .55, .55, pink)
exec(cut('# ---- 光和镜头', None).replace('A[1]', 'A[0]').replace("(((0,-1.3,.7),26,(1,.72,.25)),)", "(((0,-1.9,.7),10,(1,.72,.25)),)"))
