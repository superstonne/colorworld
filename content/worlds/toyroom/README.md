# 树屋玩具房

还没有接进 App：等看过、定好放在第几座岛以后再接。`pack/` 是已经打好的内容包（`build-world.py` 生成，不要手改）。

要接进去：
1. 把 `pack/` 复制成 `ios/ColorWorld/Resources/worlds/toyroom/`。
2. 在 `ios/ColorWorld/Resources/universe.json` 里加上它的岛，放好 `ui/island-toyroom.png` 和 `ui/island-toyroom-big.png`。
3. 顺序要改的话，改 `world.src.json` 的 `level`，重新打包。
4. 跑 `ios/tools/check-world.py`。

不做第 2 步就放进去，它会排进解锁顺序，但地图上没有岛，孩子进不去。
