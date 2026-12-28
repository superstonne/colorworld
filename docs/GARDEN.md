# 菜地：种一个，长一排

她点地里的小芽，挑一样来画，地里长出 2 到 5 个一样的，都是她画的那张。摘一个数一声，跳进篮子。摘完了小动物走过来要：「Two red carrots, please!」

没有对错：拿了别的只说出那是什么。不理它，过一会儿就收场，地里和篮子里的都留着。

## 写在 world.src.json 最外层

```json
"garden": {
  "beds": [[-2.0, 1.3], [-1.6, 1.3]],
  "plot": [-2.3, 1.02, -0.1, 1.58],
  "basket": [0.4, 1.3],
  "guest": [1.15, 1.75],
  "crops": ["carrot", "lemon"],
  "sprout": {"parts": ["M…Z"], "colors": ["#7ccb5a"]},
  "crate": {"parts": ["M…Z"], "colors": ["#d9a566"]}
}
```

- `beds`：一排长在哪，`[x, z]`，2 到 5 个，最多就长这么多。之间留 0.4 米，不要挡住动物来回走的路。
- `plot`：翻好的土，`[左, 后, 右, 前]`。这一块里不长草，`beds` 都要在里面。
- `basket`、`guest`：篮子放哪；来要菜的小动物站哪，离障碍至少 0.25 米，不要站在篮子前面挡住它。
- `crops`：能种什么，写 `wishes.json` 里的词。一个就是一个的才放，一串的（葡萄）数起来说不清。
- `sprout`、`crate`：小芽和篮子的线稿，写法和 `wishes.json` 的 `parts` 一样，每块一个颜色。
- `wishes.json` 里的 `taste`：吃完了说什么，没写就说好吃。柠檬说 "Ooh, sour!"。

改完运行 `python ios/tools/build-world.py farm --words`，再用 `python ios/tools/check-world.py farm` 查。

## App 里的分工

`Garden/Garden.swift` 种什么、长几个、怎么说；`CropStore.swift` 存档；`GardenScene.swift` 3D 里的样子；`Gardener.swift` 什么时候长、谁来要；`SeedTray.swift` 挑一样来种的盘子。

录像演示：启动参数 `-demo garden`。
