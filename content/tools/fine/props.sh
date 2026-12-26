cd "$(dirname "$0")"; PY=/f/ai/hunyuan3d/.venv/Scripts/python.exe; export PYTHONUTF8=1
while read i a b; do $PY refine.py $i $a $b 2>&1 | tail -1 | cut -c1-120; done <<L
banana 6000 5000
fence 4000 4000
mushrooms 5500 5500
tuft1 2800 2700
tuft2 2800 2700
tuft3 2800 2700
tuft4 2800 2700
tuft5 2800 2700
stone 2000 1500
stone2 2400 1700
stone3 2400 1700
apple 8000 7000
orange 6000 5000
bridge 7000 8000
L
cd app/playground && node tools/bake-lush.mjs forest_new forest-new 2>&1 | tail -1
