# 树屋玩具房

还没有接进 App：等看过、定好放在第几座岛以后再接。`pack/` 是已经打好的内容包（`build-world.py` 生成，不要手改）。

要接进去：
1. 把 `pack/` 复制成 `ios/ColorWorld/Resources/worlds/toyroom/`。
2. 在 `ios/ColorWorld/Resources/universe.json` 里加上它的岛，把 `ui/` 里的两张图复制到 `ios/ColorWorld/Resources/ui/`。建议位置 `"at": [0.72, 0.82]`（右下，灯塔和狐狸之间）。
3. 顺序要改的话，改 `world.src.json` 的 `level`，重新打包。
4. 跑 `ios/tools/check-world.py`。

不做第 2 步就放进去，它会排进解锁顺序，但地图上没有岛，孩子进不去。

小岛图是从玩具房的模型渲染的：先在 `blender/src_v1` 里跑 `python ios/tools/island/parts.py parts.npz`，再用 Blender 跑 `ios/tools/island/render.py -- parts.npz out.png 128`，裁掉空边，缩到宽 1024 和 407。
