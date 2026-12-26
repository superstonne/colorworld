# 彩虹王国的精致动物写进单独分支的内容包，只有动物，场景照旧。bash pack_rainbow.sh rabbit bird_big …
cd "$(dirname "$0")"; REPO=E:/small-business/colorworld-fine; X=E:/small-business/colorworld/content/worlds/rainbow/blender/export_v4_1; export PYTHONUTF8=1 FINE_WORK=$(pwd -W)/rainbow
python withpxr.py 量嘴 $REPO rainbow
until mkdir /tmp/colorworld-build.lock 2>/dev/null; do sleep 3; done; trap 'rmdir /tmp/colorworld-build.lock' EXIT
B="/c/Program Files/Blender Foundation/Blender 5.2/blender.exe"; run() { "$B" -b --python-exit-code 3 --python "$@" 2>&1 | grep -v "^Blender\|addon\|^$"; }
rm -rf rainbow/fine; mkdir -p rainbow/fine/actors
for a in "$@"; do run usdput.py -- $X/actors/$a.usdz rainbow/fine/actors/$a.usdz $a; done
run withpxr.py -- $REPO rainbow --fine $FINE_WORK/fine
F=$REPO/ios/ColorWorld/Resources/worlds/rainbow; run lookjaw.py -- $F/actors/*.usdz $F/fine/actors/*.usdz | grep usdz
