# 我的小岛

一块 10×10 格的空地，她想盖什么盖什么。不排在课程里，一开始就能从首页最右边进去。没有对错，没有任务，小动物开口要东西，不理也没关系。

## 怎么玩

- 下面一排选放什么，点一下岛上就放好；门自己转到能穿过墙的方向，楼梯自己朝旁边的平台上去，墙围成一圈以后点一下就盖好整片屋顶，栅栏和屋顶自己连起来。
- 锤子拿走一块（屋顶一次一整片），右上角能撤销，眼睛能掀开屋顶看里面。
- 都是白的。选着一种点「小画笔」画一张花纹；拿着大画笔点岛上的东西、或者按住它，就给那一片换花纹；点草地是涂草地。改了一张花纹，用着它的都一起变。
- 她在别的世界涂过的树、花、球，会出现在托盘最后一格里。
- 小动物（她涂过的先来）会从门进屋睡觉、爬楼梯、在岛上走；它们站的地方被放了东西就跳开。

- 再打开小岛，每种手里拿着最近画的那张花纹。
- 要几样东西时，没放够就接着说还差几个，拿走的不算；够了才谢谢她。45 秒没动静就算了。

## 代码在哪

| 文件 | 管什么 |
| --- | --- |
| `Resources/island.json` | 有哪些东西、画纸、上限、住着谁、说什么。加东西先改这里 |
| `Island/IslandGrid.swift` | 放、拿走、对齐、屋顶、什么算一间屋子（纯规则） |
| `Island/IslandWalk.swift` | 能走哪、最短的路、手指点中哪一格（纯规则） |
| `Island/IslandShape.swift` | 每样东西的形状（纯计算） |
| `Island/IslandContent.swift` | 读 island.json、存档的格式 |
| `Island/IslandStore.swift` | 存在 `worlds/_island/`，清空作品时一起清 |
| `Island/IslandScene.swift` | 3D 画面：同种同花纹的合成一个网格 |
| `Island/IslandWalker.swift` | 小动物 |
| `Island/IslandWish.swift` | 小动物要什么，只用她听过的词 |
| `Island/IslandEase.swift` | 转不动时降哪些细节（纯规则） |
| `Island/IslandPlay.swift` | 手里拿着什么、画花纹、说话 |
| `Island/IslandView.swift` | 按钮和托盘 |
| `Island/IslandDemo.swift` | `-demo island` 的录像和量快慢 |

## 规矩

- 存档新加的字段都要是可选的；不认得的种类原样留着，不丢。
- 每样东西都至少有一面把整张画露全（`testEveryPieceShowsTheWholePicture`）。
- 小动物只沿格子中间的直线走，不穿墙（`testAnimalsNeverWalkThroughWalls`）。
- 开着小岛时没有别的世界，不占两份内存；离开就放掉（`testTheIslandIsFreedAfterLeaving`）。
- 首页的小岛图由 `ios/tools/island/mine.py` 渲染。
- 连着两段（每段 3 秒）每秒不到 27 帧就降一档：先关边缘平滑，再去掉云和影子；只降不升，离开小岛才重来（`testDetailDropsOnlyWhenItStaysSlow`）。演示录像不自动降，最后专门量一次最低档。
