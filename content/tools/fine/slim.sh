# 减面，合计要在 30 万以内。先跑过 acts.sh、props.sh，并把 mesh/ 复制成 mesh-full/
cd "$(dirname "$0")"; PY=/f/ai/hunyuan3d/.venv/Scripts/python.exe; export PYTHONUTF8=1
rm -f mesh/apple.npz mesh/orange.npz mesh/bridge.npz mesh/cottage.npz mesh/banana.npz mesh/flower*.npz; $PY -c "
import refine as R      # 苹果树、橙子树、小桥、蘑菇屋、香蕉树、五丛花盲审输给原来的，网格换回原来那份
a, b = R.Glb(R.W / 'scene.glb'), R.Glb(R.OUT / 'scene.glb')
for i in ('apple', 'orange', 'bridge', 'cottage', 'banana', 'flower1', 'flower2', 'flower3', 'flower4', 'flower5'):
    p, q = [g.j['meshes'][next(n for n in g.j['nodes'] if n.get('name') == 'el_' + i)['mesh']]['primitives'] for g in (a, b)]
    for x, y in zip(p, q):
        y['attributes'] = {k: b.put(a.get(v), {'POSITION': 'VEC3', 'NORMAL': 'VEC3', 'TEXCOORD_0': 'VEC2'}[k], 34962) for k, v in x['attributes'].items()}; y['indices'] = b.put(a.get(x['indices']).astype('<u4'), 'SCALAR', 34963)
b.save(R.OUT / 'scene.glb')"
$PY slim.py rabbit 5750 0 cat 5750 0 dog 5800 0 & $PY slim.py frog 4700 0 butterfly 4600 0 duck 3700 0 bird 3650 0 fish 3150 0 &
$PY slim.py fence 2500 0 mushrooms 3150 0 stone 1100 0 stone2 1300 0 stone3 1300 0 & wait
cd app/playground && node tools/bake-lush.mjs forest_new forest-new 2>&1 | tail -1
