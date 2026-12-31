"""usdz → glb，由 convert.mjs 调用：blender -b --python convert.py -- <任务.json>
任务.json: {"jobs": [{"in": usdz, "out": glb, "keep": [不去掉贴图的材质名]}]}
保留实体名 el_<id>、材质名 paint_<id>、骨骼和整条时间轴。涂色贴图不打包，网页用线稿现画。"""
import json
import sys

import bpy


def broken():
    """Blender 读骨架时偶尔会读坏一根骨头，画出来就是一根通天的长条。好的骨头静止时只有转动，行列式是 1。"""
    return [(b.name, b.length, tuple(b.head_local), tuple(b.tail_local)) for a in bpy.data.armatures for b in a.bones
            if abs(b.matrix_local.to_3x3().determinant() - 1) > 0.01 or b.length < 1e-5]


def load(path):
    for turn in range(20):
        bpy.ops.wm.read_factory_settings(use_empty=True)
        bpy.context.scene.render.fps = 24
        bpy.ops.wm.usd_import(filepath=path, import_materials=True, set_frame_range=True)
        bad = broken()
        if not bad:
            return
        print('骨头读坏了，再读一次', path, turn, bad, file=sys.stderr, flush=True)
    sys.exit(f'{path} 读了二十次骨头都是坏的')


for job in json.load(open(sys.argv[sys.argv.index('--') + 1], encoding='utf-8'))['jobs']:
    load(job['in'])
    S = bpy.context.scene
    S.render.fps = 24
    last = 1
    for a in bpy.data.actions:
        last = max(last, int(round(a.frame_range[1])))
    S.frame_start, S.frame_end = 1, last
    for m in bpy.data.materials:
        if m.use_nodes and m.name.startswith('paint_') and m.name not in job['keep']:
            for n in [n for n in m.node_tree.nodes if n.type == 'TEX_IMAGE']:
                m.node_tree.nodes.remove(n)
    bpy.ops.export_scene.gltf(filepath=job['out'], export_format='GLB', export_yup=True, export_apply=False, export_animations=last > 1,
                              export_animation_mode='ACTIVE_ACTIONS', export_frame_range=False, export_force_sampling=True, export_optimize_animation_size=False,
                              export_skins=True, export_def_bones=False, export_cameras=False, export_lights=False, export_normals=True, export_texcoords=True)
    print('GLB', job['out'], 'frames', last, 'mats', [m.name for m in bpy.data.materials], flush=True)
