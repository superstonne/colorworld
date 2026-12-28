# 树屋玩具房

内容包在 `ios/ColorWorld/Resources/worlds/toyroom/`，排在第 9 个，做完「星空历险」的开门挑战就打开。演示：`-demo toyshow / toycup / toybear / toypuzzle / toytea`。
`pack/` 是建模交付时的那一份，玩法的字段（`feast`、`toys`）只在 Resources 那份里。

小岛在 `universe.json` 里，位置 `"at": [0.71, 0.795]`（右下，灯塔和狐狸之间；再往右下，牌子会碰到「My Growth」）。换顺序要同时改 `world.src.json`、内容包 `world.json` 和 `universe.json` 的 `level`，再跑 `ios/tools/check-world.py`。

小岛图是从玩具房的模型渲染的：先在 `blender/src_v1` 里跑 `python ios/tools/island/parts.py parts.npz`，再用 Blender 跑 `ios/tools/island/render.py -- parts.npz out.png 128`，裁掉空边，缩到宽 1024 和 407。
