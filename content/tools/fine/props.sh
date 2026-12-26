cd "$(dirname "$0")"; PY=/f/ai/hunyuan3d/.venv/Scripts/python.exe; export PYTHONUTF8=1
cp app/playground/public/worlds/forest-v4_1/scene.glb app/playground/public/worlds/forest-new/scene.glb      # 从原来的场景重新开始；草丛盲审两次都输，用原来的
while read i a b; do $PY refine.py $i $a $b 2>&1 | tail -1 | cut -c1-120; done <<L
cottage 20000 11000
flower1 7000 5500
flower2 7000 5500
flower3 7000 5500
flower4 7000 5500
flower5 7000 5500
banana 6000 5000
fence 4000 4000
mushrooms 5500 5500
stone 2000 1500
stone2 2400 1700
stone3 2400 1700
apple 8000 7000
orange 6000 5000
bridge 7000 8000
L
cd app/playground && node tools/bake-lush.mjs forest_new forest-new 2>&1 | tail -1
