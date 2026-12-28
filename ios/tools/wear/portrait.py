"""穿着的样子：读打好的 usdz（动物 + 几件衣服），用世界的卡通材质渲几个姿势。只读项目文件。
blender -b --python portrait.py -- <世界 src 目录> <动物.usdz> <动物涂好的图> <wear 目录> <衣服涂好的图目录> <输出.png> <衣服+衣服…>… [dist=6]
每套一行；dist 是镜头有多远（线按它收细，和 App 一样；小镇全景是 17）。姿势：正面、背面、走路、侧面、开心、坐下。"""
import sys
from math import *
from pathlib import Path

import bpy
import numpy as np
from mathutils import Vector

sys.dont_write_bytecode = True
A = sys.argv[sys.argv.index('--') + 1:]
SRC, ANIMAL, SKIN, WEAR, TEX, OUT = (Path(a).resolve() for a in A[:6])
exec(compile((SRC / 'toon.py').read_text(encoding='utf-8'), 'toon.py', 'exec'))      # stage()、toon()
DIST = next((float(a[5:]) for a in A if a.startswith('dist=')), 6.)
A = [a for a in A if not a.startswith('dist=')]
sys.path.insert(0, str(SRC))
import ink as pen


def thin():
    for o in bpy.data.objects:
        if o.type != 'MESH' or 'paint' not in o.data.uv_layers:
            continue
        me = o.data
        k = [i for i, m in enumerate(me.materials) if m and m.name.startswith('ink')]
        v, n, w = np.array([q.co for q in me.vertices]), np.zeros((len(me.vertices), 3)), np.zeros(len(me.vertices))
        for p in me.polygons:
            if p.material_index in k:
                for l in p.loop_indices:
                    i = me.loops[l].vertex_index
                    n[i], w[i] = me.corner_normals[l].vector, me.uv_layers['paint'].data[l].uv[0]
        me.vertices.foreach_set('co', pen.shrink(v, n, w, DIST).ravel())
        me.update()


POSE = [(10, 0), (10, 180), (77, 35), (84, 90), (112, 0), (165, 25)]
if 'sit' in A:                  # 只看坐下的几个方向
    A.remove('sit')
    POSE = [(165, y) for y in (0, 40, 90, 180, 270, 320)]
PW, PH = 380, 480
rows = []
for outfit in A[6:]:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    S = bpy.context.scene
    stage()
    ids = outfit.split('+') if outfit != '-' else []
    for f in [ANIMAL] + [WEAR / f'{i}.usdz' for i in ids]:
        bpy.ops.wm.usd_import(filepath=str(f))
    for m in bpy.data.materials:
        toon(m)
        n = m.name.split('.')[0]
        if n.startswith('paint_'):
            i = n[6:]
            next(q for q in m.node_tree.nodes if q.type == 'TEX_IMAGE').image = bpy.data.images.load(str(TEX / f'painted_{i}.png' if i in ids else SKIN))
    thin()
    S.world.use_nodes = True
    S.world.node_tree.nodes['Background'].inputs[0].default_value = (.62, .80, .92, 1)
    c = bpy.data.objects.new('c', bpy.data.cameras.new('c'))
    S.collection.objects.link(c)
    S.camera = c
    c.data.type, c.data.sensor_fit, c.data.ortho_scale = 'ORTHO', 'VERTICAL', 1.86
    S.render.resolution_x, S.render.resolution_y = PW, PH
    tmp, row = OUT.with_suffix('.tmp.png'), []
    for f, y in POSE:
        S.frame_set(f)
        d = Vector((cos(radians(y + 14)), -sin(radians(y + 14)), .20)).normalized()
        c.location = Vector((0, 0, .80)) + d * 10
        c.rotation_euler = (-d).to_track_quat('-Z', 'Y').to_euler()
        S.render.filepath = str(tmp)
        bpy.ops.render.render(write_still=True)
        im = bpy.data.images.load(str(tmp))
        a = np.empty(PW * PH * 4, 'f')
        im.pixels.foreach_get(a)
        bpy.data.images.remove(im)
        row.append(a.reshape(PH, PW, 4))
    rows.append(np.concatenate(row, 1))
W = np.concatenate(rows[::-1], 0)
o = bpy.data.images.new('o', W.shape[1], W.shape[0])
o.pixels.foreach_set(W.ravel())
o.filepath_raw, o.file_format = str(OUT), 'PNG'
o.save()
tmp.unlink()
