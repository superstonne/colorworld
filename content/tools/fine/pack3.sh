# 等到没有别人在用 Blender，再把 mesh/ 里做好的元素写进 usdz，配上下巴，放进单独分支的内容包。ACTORS="rabbit cat" 只重写这几只
cd "$(dirname "$0")"; REPO=E:/small-business/colorworld-fine; X=E:/small-business/colorworld/content/worlds/forest/blender/export_v4_1
mkdir -p fine/actors; cp app/content/worlds/forest_new/lush{.json,.bin,-form.bin,-demo.json} fine/
SCENE=$(python -c "
import glob,os;print(*[os.path.basename(f)[:-4] for f in sorted(glob.glob('mesh/*.npz')) if not os.path.exists('$X/actors/'+os.path.basename(f)[:-4]+'.usdz')])")
python -X utf8 withpxr.py 量嘴 $REPO forest
until mkdir /tmp/colorworld-build.lock 2>/dev/null; do sleep 3; done; trap 'rmdir /tmp/colorworld-build.lock' EXIT
B="/c/Program Files/Blender Foundation/Blender 5.2/blender.exe"; run() { "$B" -b --python-exit-code 3 --python "$@" 2>&1 | grep -v "^Blender\|addon\|^$"; }
for a in $ACTORS; do run usdput.py -- $X/actors/$a.usdz fine/actors/$a.usdz $a; done
run usdput.py -- $REPO/ios/ColorWorld/Resources/worlds/forest/scene.usdz fine/scene.usdz $SCENE
run withpxr.py -- $REPO forest --fine E:/small-business/colorworld/content/worlds/forest/blender/refine_v1/fine
F=$REPO/ios/ColorWorld/Resources/worlds/forest; run lookjaw.py -- $F/actors/*.usdz $F/fine/actors/*.usdz | grep usdz
