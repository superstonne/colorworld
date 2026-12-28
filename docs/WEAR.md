# 给动物穿的衣服：模型和玩法之间的约定

海边小镇的九件衣服。模型和玩法分头做，都照这里写的来。

## 编号

| 元素 id | word | 穿在哪（slot） | 说明 |
|---|---|---|---|
| `tshirt` | t-shirt | top | |
| `sweater` | sweater | top | 长袖 |
| `dress` | dress | whole | 占 top 和 bottom |
| `skirt` | skirt | bottom | |
| `shorts` | shorts | bottom | |
| `pants` | pants | bottom | |
| `cap` | cap | head | 耳朵从帽子里穿出来 |
| `socks` | sock，`count` 2 | socks | 一双一张纸 |
| `shoes` | shoe | shoes | 沿用镇上已有的那双，旧的涂色纸和色块编号不动 |

## 每件衣服要两样东西，共用一张涂色纸

1. **挂着的**：`scene.usdz` 里的普通元素 `el_<id>`，挂在商店旁边的晾衣绳或衣架上，帽子、袜子放在旁边。和别的元素一样有 lines.png、regions.png、camera.json。
2. **穿着的**：`content/worlds/<世界>/wear/<动物>/<id>.usdz`，打包后在 `Resources/worlds/<世界>/wear/<动物>/`。
   - 格式和 `actors/*.usdz` 完全一样：一个 SkelRoot，一张网，材质 `paint_<id>` 和 `ink`，UV 叫 `paint`。
   - 骨头的名字、顺序、静止姿势、整条时间轴都和那只动物的模型一样。App 让它和动物同时播同一段动作，不另外挂在某根骨头上。
   - 里面不放脚下的影子。
   - 正面的 UV 照着涂色纸投影，和挂着的那件对得上：纸上画的每一笔都要出现在穿着的衣服上。背面可以用同一张画的镜像。
   - 一件不超过 2500 个三角形（算描边）。

先做兔子（`forest/actors/rabbit.usdz`）。小猫、小鸭子以后先只做 `cap`。

## 写进 world.src.json 的

模型交付时把这几条加进 `content/worlds/seaside/world.src.json` 的 `elements`（`shoes` 已经有了），再重新打包。词都用小写，t-shirt 带连字符。

```json
"tshirt":  {"name": "短袖", "word": "t-shirt", "type": "thing", "wear": "top"},
"sweater": {"name": "毛衣", "word": "sweater", "type": "thing", "wear": "top"},
"dress":   {"name": "连衣裙", "word": "dress", "type": "thing", "wear": "whole"},
"skirt":   {"name": "短裙", "word": "skirt", "type": "thing", "wear": "bottom"},
"shorts":  {"name": "短裤", "word": "shorts", "type": "thing", "wear": "bottom"},
"pants":   {"name": "裤子", "word": "pants", "type": "thing", "wear": "bottom"},
"cap":     {"name": "棒球帽", "word": "cap", "type": "thing", "wear": "head"},
"socks":   {"name": "袜子", "word": "sock", "count": 2, "type": "thing", "wear": "socks"}
```

- 只换穿着的模型时，放进 `content/worlds/<世界>/wear/<动物>/`，运行 `python ios/tools/build-world.py seaside --wear`。哪只动物有哪件的模型，哪只就会来穿，App 不用改。
- `lost`：会被风吹跑的，写落在哪：`[{"how": "under", "by": "umbrella", "at": [x, y, z]}]`，`at` 是落下以后底面的中心。
- `shop`：`counter` 客人站的地方，`fit` 试穿的地方，`guests` 谁来买。`python ios/tools/check-world.py seaside` 会查这几样。
- App 里的分工：`Wear/Wear.swift` 换哪件、怎么说；`Clothes.swift` 衣服跟着动物动；`WearStore.swift` 衣柜存档；`Wardrobe.swift` 什么时候换、演给她看。

## 兔子的尺寸（米，静止姿势，面朝 +X）

- 身子 z 0.18 到 0.58，最宽处 z 0.34，前后 ±0.20、左右 ±0.21。尾巴在背后 (-0.20, 0, 0.30)，半径 0.083，要露出来。
- 右胳膊从 (0, -0.137, 0.49) 往 (0.29, -0.64, -0.71) 方向伸，粗 0.075。左胳膊在静止姿势里是举起来的，动起来才放下，袖子要跟着 `armL` 转。
- 腿只露出 z 0.16 到 0.25 这一小截：短裤和长裤靠裤脚的高低分开，长裤盖到脚面。
- 脚是椭球，中心 (0.044, ±0.122, 0.064)，半径 (0.171, 0.120, 0.098)。
- 头的中心 (0.015, 0, 0.797)，半径 (0.264, 0.328, 0.264)；耳朵根在 y ±0.13、z 0.99。眼睛上沿约 z 0.88，帽檐不要盖住。

## 会一起穿的

上衣盖住裤腰；袜子在鞋里面，鞋口上要看得见一截；毛衣可以配裙子。每两件之间留 0.006 米以上，免得闪。
要看这几段动作有没有穿模：`idle`、`move`、`happy`、`sleep`（坐下，腿往前伸）、`talk`。

## 重新做衣服

`ios/tools/wear/`：

- `garments.py`：九件的形状。每件两个样子共用一套网格：`hang` 挂着的（涂色纸从它投影），`wear` 穿着的（照兔子身子的算式往外撑一圈，骨头权重也用身子的）。
- `wear.py`：`python ios/tools/wear/wear.py seaside <画板文件夹>`，写出 `content/worlds/seaside/wear/rabbit/<id>.usdz`，并报每件的三角形数，和纸上能涂的地方有多少看得到（现在 93% 到 99%，剩下的是墨线边上的窄边）。
- `portrait.py`：在 Blender 里给兔子穿上，按几个动作出图。

毛茸茸的兔子也能穿：衣服只比身子大 0.01 米左右，长毛会戳出来，所以穿上哪一类，压在那一类底下的毛就整片不画，脱了再放出来（`Toon.tuck`）。哪片毛被哪一类压着，是 `fur.py` 照着 `wear/` 里的衣服算好写进模型的：**衣服的形状改了、加了新的，要重跑一次 `python ios/tools/fur.py seaside rabbit`**，`WearTests` 会查。

录像演示 `-demo wear`：兔子把九件一套一套换上。
