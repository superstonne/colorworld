# 树屋玩具房

内容包已经在 `ios/ColorWorld/Resources/worlds/toyroom/`，但 `world.src.json` 里写着 `"draft": true`：孩子那边看不到，不进解锁顺序，只有演示进得去（`-demo toyshow / toycup / toybear / toypuzzle / toytea`）。
`pack/` 是建模交付时的那一份，玩法的字段（`feast`、`toys`、`draft`）只在 Resources 那份里。

定好放在第几座岛以后：
1. 在 `ios/ColorWorld/Resources/universe.json` 里加上它的岛，放好 `ui/island-toyroom.png` 和 `ui/island-toyroom-big.png`。
2. 顺序要改的话，改 `world.src.json` 的 `level`。
3. 删掉 `world.src.json` 和内容包 `world.json` 里的 `draft`。
4. 跑 `ios/tools/check-world.py`。
