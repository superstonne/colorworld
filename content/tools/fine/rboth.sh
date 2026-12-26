# rboth.sh 名字 '<NEAR>' 端口 [plain|strokes]：彩虹王国同一镜头，上旧下新
cd "$(dirname "$0")/app/playground"; rm -rf ../../shots/$1-old ../../shots/$1-new
NEAR=$2 PORT=$3 WORLD=rainbow-v4_1 timeout 90 node tools/near.mjs ../../shots/$1-old ${@:4} 2>&1 | grep -i "error" & NEAR=$2 PORT=$(($3+1)) WORLD=rainbow-new timeout 90 node tools/near.mjs ../../shots/$1-new ${@:4} 2>&1 | grep -i "error" & wait; cd ../..; python pair.py $1-old $1-new $1
