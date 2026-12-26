"""让 ios/tools/build-world.py 在 Blender 自带的 Python 里跑（只有它有 pxr）：它没有 Pillow 和 scipy，嘴的位置先在外面量好传进来。
blender -b --python withpxr.py -- <仓库> <世界> --fine <文件夹>（先跑 python withpxr.py 量嘴 <仓库> <世界>）"""
import sys, json, types, runpy, zipfile, io
from pathlib import Path
H = Path(__file__).parent
if '--' not in sys.argv:
    repo, world = Path(sys.argv[2]), sys.argv[3]; sys.path.insert(0, str(repo / 'ios/tools')); import mouths; from PIL import Image
    pack = repo / 'ios/ColorWorld/Resources/worlds' / world; out = {}
    for k, v in json.load(open(repo / f'content/worlds/{world}/cast.json', encoding='utf8'))['roles'].items():
        if v.get('jaw'):
            z = zipfile.ZipFile(pack / f'actors/{k}.usdz'); out[k] = mouths.measure(Image.open(io.BytesIO(z.read(next(n for n in z.namelist() if n.endswith(f'paint_{k}.png'))))), v['mouth'])
    json.dump(out, open(H / 'mouths.json', 'w')); print(out); sys.exit()
a = sys.argv[sys.argv.index('--') + 1:]; repo = Path(a[0]); sys.path.insert(0, str(repo / 'ios/tools'))
pil = types.ModuleType('PIL'); pil.Image = types.ModuleType('PIL.Image'); pil.Image.open = lambda p: Path(p).stem.removeprefix('paint_'); pil.Image.Image = object; sys.modules.update({'PIL': pil, 'PIL.Image': pil.Image})
sp = types.ModuleType('scipy'); sp.ndimage = types.ModuleType('scipy.ndimage'); sys.modules.update({'scipy': sp, 'scipy.ndimage': sp.ndimage})
import tempfile, functools; tempfile.TemporaryDirectory = functools.partial(tempfile.TemporaryDirectory, ignore_cleanup_errors=True)      # Windows 上 usd 还占着文件
import mouths
import shutil
M = json.load(open(H / 'mouths.json')); mouths.measure = lambda who, mouth: tuple(M[who])
pack = repo / 'ios/ColorWorld/Resources/worlds' / a[1]; src = Path(a[3]); roles = json.load(open(repo / f'content/worlds/{a[1]}/cast.json', encoding='utf8'))['roles']; world = json.load(open(pack / 'world.json', encoding='utf8'))
for f in src.rglob('*'):
    if f.is_file(): t = pack / 'fine' / f.relative_to(src); t.parent.mkdir(parents=True, exist_ok=True); shutil.copy2(f, t)
for e in world['elements']:
    f = pack / 'fine' / (e.get('file') or '-')
    if f.exists() and roles.get(e['id'], {}).get('jaw'):
        got = mouths.add(f, e, roles[e['id']]['mouth']); assert all(e['anims'][k] == v for k, v in got.items()), got
