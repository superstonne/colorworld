# 世界内容包怎么做

一个世界的美术和配置放在 `content/worlds/<id>/source/`，运行 `python ios/tools/build-world.py <id>` 生成 App 用的内容包 `ios/ColorWorld/Resources/worlds/<id>/`。App 代码里不写死任何世界。小动物许愿想吃的东西和颜色两个世界共用，不属于哪个世界，写在 `ios/ColorWorld/Resources/wishes.json`（见 SPEC 5.7）。每天的惊喜会来什么、每个世界的门口在哪，写在 `ios/ColorWorld/Resources/daily.json`（见 SPEC 5.10）；新世界没写门口也行，自己会找空地。

加一个新世界的完整步骤见 [`NEW-WORLD.md`](NEW-WORLD.md)。

## 美术要求

所有线稿都是**白底黑线**，线条闭合，不要阴影、灰色、渐变：

| 文件 | 内容 | 要求 |
|---|---|---|
| `map.png` | 整张世界：天空、远山、地面、河流、树、花、桥… | 宽高能被 4 整除（例如 3072×2304）；环境元素都从这里切 |
| `actors/<名字>.png` | 每个会走动的角色一张 | 侧面、朝右；部件之间要有分界线（耳朵和头、尾巴和身体分开） |

比手指还小的碎块孩子点不中，工具会把小于 80 像素的碎块并进旁边。

## world.src.json

```json
{
 "id": "forest", "version": 1, "name": "生命森林", "en": "Forest of Life", "level": 1,
 "paper": "#f7f1e3", "map": "map.png", "start": {"x": 1300, "y": 1300, "zoom": 0.55},
 "elements": [ ... ]
}
```

坐标都是美术图上的像素，原点在左上角。

### 环境元素（不离开原位）

```json
{"id": "river", "kind": "scenery", "name": "小河", "word": "water",
 "seeds": [[1838, 1100], [2051, 2100]], "motion": "flow", "z": 1}
```

- `seeds`：在元素的每一块里点一个点。一条河被桥分成两段，就点两个点。两个元素不能点到同一块。
- `word`：考核用的英语词；`say`：只念不考的词（如 sky、bridge）。
- `zh`：词的中文意思，和 `name` 不一样时才写（`name` 是「苹果树」、`word` 是 apple，`zh` 写「苹果」）。改完名字和词运行 `python ios/tools/build-world.py forest --words`。
- `size`：`big`、`small`、`long`、`short`，和同类比出来的。同一个词里大小都有时，小任务才会问 "Find the big bird."
- `also`：它同时也是什么。苹果树的 `word` 是 apple、`also` 是 tree，问树时点它也算对；写了 `also` 时 `size` 说的是这个。
- `can`、`cannot`：这只动物会什么、不会什么，写 `talk.json` 里口令的 id。只写一眼就清楚的；说不清的两边都不写，就不会拿来问（故事里的鱼会跳出水面，所以鱼不写 jump）。
- `body`：身体的部位，涂色时会说 "It has two ears."、"Two blue ears!"。`word` 单数英文，`name` 中文，`count` 几个（一个不写），`zh` 连数目的中文（要包含 `name`），`regions` 涂色纸上的哪几块（`labels.bin` 里的编号）。
- `motion`：`flow` 水流、`sway` 摇摆、`drift` 飘、`glow` 发光、`twinkle` 闪、`spin` 正对着转（风车、摩天轮）、`whirl` 绕竖轴转（旋转木马）、`none`。
- `wear`、`lost`：能穿的、会被风吹跑的；世界最外层的 `shop` 是服装店。写法见 [`WEAR.md`](WEAR.md)。
- 世界最外层的 `garden` 是菜地：她画一个，长出一排。写法见 [`GARDEN.md`](GARDEN.md)。
- 世界最外层的 `spring` 是颜色喷泉：点涂好的喷泉，她涂过什么颜色就喷什么颜色。`by` 是哪个元素，`top` 水从哪里出来 `[x, y, z]`，`pool` 落在多大的一圈里（米），`low` 水面多高，`guest` 来看的小动物站哪 `[x, z]`。录像演示 `-demo spring`。
- 世界最外层的 `mirror` 是一面镜子：点它，涂好的小动物来照，点哪里说哪里、数有几个。`at`、`guest` 是镜子和小动物站哪 `[x, z]`，`size` 多高（米），`prop` 怎么画。部位写在动物的 `body` 里：每一个在涂色纸上哪里写在 `spots`，`[x, y, 多大一圈]`，纸是 800 × 600；眼睛、鼻子没有自己的块，`regions` 写空的。录像演示 `-demo mirror`。
- 世界最外层的 `parade` 是大游行：点气球摊，小动物来要几个什么颜色的气球，拿到了走一圈。`at`、`guest`、`size`、`prop` 和 `mirror` 一样，`way` 是一圈走过哪几处 `[[x, z], …]`。录像演示 `-demo parade`。
- 世界最外层的 `doing` 是「它在做什么」：点一处涂好的地方，一只小动物过去做一件事，问一句、答一句；都忙起来了再听一句动作，找是谁。`spots` 每处写 `by` 点哪个元素、`act` 做什么（swim、sleep、eat、jump、run、walk、fly，各用一次）、`from` 先走到哪 `[x, z]`；`at` 在哪里做 `[x, y, z]`，`loop` 游多大的圈，`fits` 身子多大的才上得去，`way` 跑和走绕过哪几处。录像演示 `-demo doing`。
- 世界最外层的 `tent` 是「帐篷里是谁」：点涂好的帐篷，两三只涂好的小动物钻进去，一只从门帘里露出一点，说它的颜色和身上有什么（动物的 `body`），她从自己的画里挑。`by` 哪个元素，`door` 门帘在哪 `[x, y, z]`（y 是地面），`size` 门多宽、多高，`front` 门前站哪 `[x, z]`，`line` 后来的在哪几处等。录像演示 `-demo tent`。
- 世界最外层的 `welcome` 是「迎接客人」：点涂好的城堡，客人来敲门、问好、说心情，她点出听到的是哪张脸，难过的送一样东西，最后跳舞。`by` 哪个元素，`host` 谁迎客，`at` 客人站哪、`greeter` 迎客的站哪 `[x, z]`，`party` 三处跳舞的地方，`gifts` 能送什么（`by` 元素；世界里的那个拿不起来时写 `prop` 另画一个，第一种颜色换成她涂的）。录像演示 `-demo welcome`。
- 世界最外层的 `patrol` 是「潜水艇巡游」：点涂好的潜水艇，问一只在哪里，她点哪只灯就照哪只，照对了它做一个动作，问它在做什么。`by` 哪个元素（要会漂，`motion` 是 `drift`），`stops` 能开到哪几处，船身正中 `[x, y, z]`，要离动物的家和别的东西远一点。至少涂好两种动物才开。录像演示 `-demo patrol`。
- 世界最外层的 `feast` 是「水果宴」：点涂好的宴会桌，客人站到桌边，盘子盖着露出一点，她猜是什么水果，掀开分给大家。`by` 哪个元素，`seats` 客人站哪 `[x, z]`，`plates` 盘子上原来摆着的元素，`fruits` 有哪些水果：写了 `by` 的是世界里的元素，涂好才上桌；没写的是 wishes.json 里的词，`colors` 是没画过时每一块的颜色；`isMany` 是本来就一串的。录像演示 `-demo feast`。
- 世界最外层的 `tale` 是要她帮忙的小故事，点涂好的 `by` 开始，`who` 难过了。`seek` 是找妈妈：`goal` 找谁，`call`、`zh` 管它叫什么，她点对了就过去。`cheer` 是躲起来难过：`hide` 躲在哪、`front` 出来站哪、`friends` 朋友站哪，`likes` 最爱吃什么（要在 `feast` 的 `fruits` 里，不能靠元素）。`plot` 是有几幕的：`cast` 谁来演、站哪 `[x, z]`（在自己家里的写 `[]`），`needs` 少了谁、哪样没涂好就不开始，`shots` 一幕一幕写：`who` 谁说（没写是旁白，`tapped` 是她刚点对的那只），`en`、`zh`、`key` 说什么，`act` 谁做什么（hop、whirl、dance、gloom、eat、sleep），`go` 谁走到哪，`thing` 台上那样东西（`of` 照哪个元素做，写了 `size` 是另做一个小的，没写是把原来那个拿走；或者 `food` 和 `colors`；`at` 飞到 `[x, 高, z]`，`on` 到谁手上，`gone` 收走），`tap` 等她点哪几个里的一个（`thing` 是台上那样东西），`sees` 话里说到、要一起看见的元素（"It's under the table!" 的桌子；说话的、台上的、要点的不用写，镜头自己找看得清的角度，见 Framing.swift），`with` 这几只都在才演。句子里的 `{color}` 换成她涂的颜色。没来的，它说话的几幕跳过。三种写一个。同一个世界还想要别的几幕故事，写在 `more` 里，每个有自己的 `by`、`who`、`plot`。另外可以写 `skills`：`by` 点哪个元素开始「本领大集合」，她点一个动作，会的一起做（动物的 `can`、`cannot`）；录像演示 `-demo skills`。录像演示 `-demo tale`（躲起来的）、`-demo seek`（找妈妈的）、`-demo plot-farm`（有几幕的，后面写世界）。
- 世界最外层的 `tidy` 是「一起收拾」：点涂好的 `by`，涂好的 `things` 飞到各处，老师（`teacher`）问在哪里，她找到了再听一句放哪里，点那个地方。`spots` 会飞到哪，`how` 是 in、on、under，`at` 是东西底边的正中 `[x, y, z]`，至少四处、说法不重复；`homes` 收到哪，每处至少三个位置。演完都飞回原处。录像演示 `-demo tidy`。
- 世界最外层的 `movie` 是「我的星空电影」：点 `by`，下面摆出她在各个世界画过的，挑三样，`who` 用固定句式连成六句话，台上（`at`，`[x, y, z]`）跟着演；点 `forget` 是帮它记起来，猜一个问她是不是。`seats` 第一处是讲的那只，其余是观众，写 `[x, z]`。录像演示 `-demo movie / forget`。
- 世界最外层的 `toys` 是玩具房的几样玩法，各写各的，没写的就没有：`show` 我带了什么，`cup` 插笔筒，`gift` 有一只没有玩具、大家一人拿来一样，`puzzle` 拼图。`by` 是点哪个开始，`things` 是能拿的玩具，站的地方写 `[x, z]`，`cup.at` 是笔底放在哪 `[x, y, z]`。录像演示 `-demo toyshow / toycup / toybear / toypuzzle`，茶会用 `feast`，演示 `-demo toytea`。
- `feast.keepsPlates`：`plates` 写的就是盘子，不是盘子上的水果，盖上时盘子留着。
- 世界最外层的 `"draft": true`：还没定好排在第几个，孩子那边看不到，不进解锁顺序；只有演示点名要看时才进得去。定好以后删掉这一行，再给它放一座岛。
- `z`：叠放次序，越大越靠前。

### 角色（会走动）

```json
{"id": "rabbit", "kind": "actor", "name": "兔子", "word": "rabbit", "image": "actors/rabbit.png",
 "x": 900, "y": 1600, "height": 170, "foot": [440, 650], "behavior": "hop",
 "roam": [250, 1350, 1400, 450],
 "parts": [
  {"id": "body", "seeds": [[450, 470]], "pivot": [450, 560]},
  {"id": "ear-front", "parent": "head", "seeds": [[690, 110]], "pivot": [685, 250], "role": "ear"}
 ]}
```

- `x, y`：在世界里站的位置；`height`：在世界里多高；`foot`：角色图上脚踩地的点。
- `behavior`：`hop` 跳、`walk` 走、`fly` 飞、`swim` 游、`float` 漂、`dive` 在整个世界里到处游（海底用；动起来和飞一样，说话说 swim）。
- `roam`：能走动的范围 `[x, y, 宽, 高]`，世界坐标。
- `parts`：部件。`seeds` 是角色图上属于这个部件的块（每块点一个点）；`pivot` 是转动支点；`parent` 是挂在哪个部件上，只有一个部件没有 parent（根部件）；没指定的块都并给根部件。
- `role`：部件怎么动：`ear` 抖、`tail` 摇、`head` 点头、`wing` 扇、`fin` 摆、`none`。

## 生成的内容包

| 文件 | 内容 |
|---|---|
| `world.json` | App 读的配置（种子点已经换成色块编号、纸面坐标） |
| `map/tile_*.png` | 世界线稿分块，透明底 |
| `map/hit.bin` | 点击查找表，每 4×4 像素一格 |
| `sheets/<元素>/labels.bin` | 色块编号，1600×1200 个 UInt16，raw deflate 压缩 |
| `sheets/<元素>/lines.png` | 线条 |
| `sheets/<元素>/sheet.json` | 哪些块属于这个元素 |

每个元素一张 800×600 的涂色纸（位图 1600×1200）。环境元素的纸在世界里对应 `rect`，角色的纸按 `scale` 缩放后站在 `x, y`。
