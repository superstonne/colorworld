"""看穿着的样子合不合身：把动物和衣服按同一帧的骨头摆好，出图，并数出有多少身体的点戳到衣服外面。
python fit.py 动物.npz 输出.png 衣服[+衣服…] …      动物.npz 用 read_actor.py 读出来（帧要读全）"""
import sys
import numpy as np
from PIL import Image
from pathlib import Path
sys.path[:0] = [str(Path(__file__).parent), str(Path(__file__).parents[1] / 'kid')]
import garments as G
import look

COL = dict(tshirt=('#ff7a59', '#ffd45e', '#ffffff'), sweater=('#8e6bff', '#b9a2ff', '#ffd45e'), dress=('#ff9fc0', '#ff6f91', '#ffffff'), skirt=('#34c7a0', '#ffd45e', '#ffffff'),
           shorts=('#4c8fe0', '#2f5fa8', '#ffffff'), pants=('#4c6fae', '#8a5a3c', '#cfe0ff'), cap=('#ff5b5b', '#2f6fd0', '#ffffff'), socks=('#ffffff', '#ff6f91', '#5ac8fa'), shoes=('#ffd45e', '#ffffff', '#ff7a59'))
rgb = lambda h: tuple(int(h[i:i + 2], 16) for i in (1, 3, 5))


def pose(P, W, M):
    return np.einsum('ij,ijk->ik', W, np.einsum('nj,kjl->nkl', np.c_[P, np.ones(len(P))], M)[..., :3])


def weights(part, joints):
    W = np.zeros((len(part.wear), len(joints)))
    for b, v in part.bones.items():
        W[:, joints.index(b)] += v
    return W / W.sum(1, keepdims=True)


if __name__ == '__main__':
    d = np.load(sys.argv[1])
    J = [j.split('/')[-1] for j in d['joints']]
    keep = d['mat'] != 'ink'
    F = d['faces'][keep]
    w = G.Rabbit()
    # 骨头矩阵是动物文件里的坐标，点也是，单位米、z 朝上
    views = [(1, (1, .25, .12)), (28, (-1, .5, .2)), (76, (1, -.6, .15)), (91, (.2, 1, .1)), (115, (1, 0, .3)), (160, (1, .5, .35)), (220, (1, -.3, .1))]
    rows = sys.argv[3:]
    page = Image.new('RGB', (380 * len(views), 520 * len(rows)), (226, 238, 214))
    for r, row in enumerate(rows):
        parts = [(p, dict(zip((G.A, G.B, G.C), COL[g]))[p.region]) for g in row.split('+') for p in G.make(g, w)]
        for c, (t, eye) in enumerate(views):
            M = d['f%d' % t]
            sets = [(pose(d['points'], d['weights'], M), F, [(222, 200, 172)] * len(F), 0.)]
            for p, q in parts:
                f = np.where(p.faces >= 0, p.faces, p.faces[:, [2]])
                sets.append((pose(p.wear, weights(p, J), M), f, [rgb(q)] * len(f), p.line))
            page.paste(look.shot(sets, eye, size=(380, 520), span=1.62), (c * 380, r * 520))
        print(row, '三角形（连描边）', 2 * sum((p.faces[:, 3] >= 0).sum() + len(p.faces) for p, _ in parts))
    page.save(sys.argv[2])
