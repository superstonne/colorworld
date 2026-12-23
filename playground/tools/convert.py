"""usdz → glb，由 convert.mjs 调用：blender -b --python convert.py -- <任务.json>
任务.json: {"jobs": [{"in": usdz, "out": glb, "keep": [不去掉贴图的材质名]}]}
保留实体名 el_<id>、材质名 paint_<id>、骨骼和整条时间轴。涂色贴图不打包，网页用线稿现画。"""
import json
import sys

import bpy

for job in json.load(open(sys.argv[sys.argv.index('--') + 1], encoding='utf-8'))['jobs']:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    S = bpy.context.scene
    S.render.fps = 24
    bpy.ops.wm.usd_import(filepath=job['in'], import_materials=True, set_frame_range=True)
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
