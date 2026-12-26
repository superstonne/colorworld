# 怎么加一个新世界

加一个世界主要是填内容文件、放模型，App 代码里不写死任何世界。缺什么、写错什么，检查工具会直接说。

## 步骤

1. **开头。** 生成模板，同时列出还缺什么：
   ```
   python ios/tools/new-world.py farm --name 欢乐农场 --en "Happy Farm"
   ```
2. **填内容。** 改 `content/worlds/<id>/world.src.json`：有哪些东西、英语词、主角是谁、教到阶梯哪几级、门怎么开。
3. **放模型。** 按 [`ASSET-CONTRACT.md`](ASSET-CONTRACT.md) 把 Blender 交付物放进 `content/worlds/<id>/blender/`。
4. **打包。** `python ios/tools/build-world.py <id>`。之后只改名字、词、类型、教学规则时加 `--words`，不用交付物。
5. **算光照。** `node playground/tools/bake-light.mjs <id> <public/worlds 里的目录>`，再打包一次。
6. **小岛。** `ios/ColorWorld/Resources/universe.json` 里已经有八座岛；第九座在那里加一行，图放进 `Resources/ui/`。
7. **检查。** `python ios/tools/check-world.py <id>`，到没有「错」为止。编译前云端也会查一遍所有世界。
8. **声音。** `python ios/tools/voice-lines.py <id>` 列出这个世界要说的每一句、还差哪些没录；没录的先用系统朗读。背景音乐放 `ios/ColorWorld/Resources/sounds/<id>-music.m4a`，动物叫声放 `sounds/<元素 id>.m4a`，没有就安静。

### 说话人 cast.json

每个会动的角色都能开口，一开口左下角的头像就换成它。`content/worlds/<id>/cast.json` 里一只一行，改完运行 `build-world.py <id> --cast`：

```json
{"roles": {"cat": {"face": [0.547, 0.42, 0.66], "mouth": [0.55, 0.515, 0.07, 0.075], "voice": {"pitch": 1.4, "rate": 0.37}}}}
```

- `face`：头像取它那张线稿的哪一块，`[中心 x, 中心 y, 边长]`。x 是画宽的几成，y 和边长是画高的几成。
- `mouth`：嘴，`[中心 x, 中心 y, 宽, 张到最大时的高]`。线稿里嘴本来张得很大的，再加第五个数：最小张到几成才盖得住。
- `jaw`：写 `true`，它在世界里站着说话、吃东西时嘴会一张一合。运行 `build-world.py <id> --mouths` 给模型补上下巴（完整打包时会自动补）。嘴要画成张开的、里面有红舌头，工具靠它认嘴；涂色的位置不变，孩子以前的画照样对得上。尖嘴的鸟和鸭子先不要写。
- `voice`：`pitch` 高低、`rate` 快慢，每只要不一样；`name` 是录音用的文件夹，不写就用元素 id。

少写一只，检查时会报错。主播在 `Resources/host.json`，所有世界共用。

小故事（`stories.json`）可以后补，没有也能玩，检查时只提醒。

### 实景 lush.src.json（每个世界都要有）

涂好的东西长出草、小花、树叶，水会动，天上有大朵的云。App 代码对所有世界都一样，只看内容包里有没有 `lush.json`；没有就算错。

1. 把 `content/worlds/rainbow/lush.src.json` 复制到新世界改一改，云图 `lush-clouds.jpg` 也复制过去（或者 `node tools/bake-clouds.mjs <id>` 重画一张）。
2. 在 `playground/` 运行 `node tools/bake-lush.mjs <id> <public/worlds 里的目录>`，要先有那个目录里的 `soft.png`。`soft.png` 必须用这个世界自己的模型算（`lush-sample` 分支的 `playground/tools/bake.mjs`），拿别的世界的顶替，草地会在不该秃的地方秃。
3. `node tools/lush-preview.mjs <存到哪> nice world=<id> from=<目录>` 出图看；加 `plain` 是没涂的样子，加 `near` 每样东西看近景。

| 字段 | 写什么 |
|---|---|
| `grass.on` | 哪些元素长草。`each` 每平方米几丛，`edge` 岛边往外垂几成，`tall` 高矮（米） |
| `bloom.like` | 小花照哪几朵花的颜色开 |
| `leaf.on` | 哪些树长叶子 |
| `like` | id 不是森林那几种（tree、apple、orange、banana、cottage、tuft、flower）的，照哪一种长，例如 `{"tree_big": "tree"}` |
| `made` | 直接写是什么做的：wood、stone、leaf、soil、mountain、none。塔和城堡这种又大又光滑的不要写 stone，看起来像发霉 |
| `water`、`ground`、`clear` | 哪些是水、哪些算地面（类别名）、哪些地方不长草；再写 `"snug": true` 时只让开贴着地面的那一圈，屋檐底下照样长（新世界都写上） |
| `round`、`soft` | 磨圆的（太阳月亮）、外面套一层软云的（云） |
| `land` | 岸边算法里哪些是地面，不写是草地、sand、path |
| `walk`、`demoViews` | 走进草里看的镜头；截图用的近景（一定要有 `water` 这个名字） |

花草一共不能超过 `limit` 个三角形、`patches` 块；超了工具会自己把草均匀变稀。岛要在 15 米见方以内。

## world.src.json 里的规则

| 字段 | 写什么 |
|---|---|
| `level` | 第几个世界，从 1 开始，不能重复；和 `universe.json` 里的岛对上 |
| `symbol` | 名牌上的小图标（SF Symbols 名字），不写用星星 |
| `borrow` | 从哪些世界借现成的模型，例如 `["forest"]` |
| `heroes` | 主角，涂活它们门才出现 |
| `first`、`leads` | 先请孩子涂哪个；涂好这个带到哪个。不写就近找 |
| `lesson` | 教什么、怎么问、门怎么开，见下 |

### lesson

```json
"lesson": {
 "rungs": ["word", "size"],
 "prompts": ["Find the {}.", "Where is the {}?"],
 "door": {"opens": "heroesAwake", "asks": "heroNames", "questions": 10}
}
```

- `rungs`：学到语言阶梯的哪几级。`word` 名字、`act` 看谁在做动作、`size` 大小、`color` 颜色、`give` 喂食、`shape` 形状、`pair` 颜色加形状、`trio` 大小加颜色加形状、`number` 数字、`place` 方位（in、on、under）。`shape`、`pair`、`trio` 要有魔法宝石；`number`、`place` 不用宝石，写法见下面。每一级仍然等上一级听懂了才开。`act` 要至少两只会动、有 `word` 的动物，动作写在 `talk.json`（`doing` 是「正在做」的说法，`shown` 是可以拿来问的）；`give` 要至少两种不同名字的动物，吃的在 `wishes.json`。
- `prompts`：问法，轮着用，`{}` 换成要找的东西。这里只改英文题目，中文帮助不跟着变。
- `door.opens`：门什么时候出现。`heroesAwake` 主角都涂活了就出现（词先学会了也出现）；`mastered` 要考的先学会：名字七成能自己听懂，考宝石的还要练过宝石。
  按模拟（每天玩 20 分钟，每 10 分钟最多 3 题），`mastered` 的世界教 15 个新词要 20 天左右，教 8 个新词要 10 天左右；`heroesAwake` 三四天。后面的世界建议用 `heroesAwake`，或者每个世界只教 8 个左右的新词。
- `door.asks`：考什么。`heroNames` 主角的名字，一个一题；`gems` 魔法宝石。
- `door.questions`：最多几题。

`opens` 和 `asks` 可以随意搭配。改完运行 `build-world.py <id> --words`。

### 每样东西

名字和词怎么写见 [`CONTENT.md`](CONTENT.md)。另外：

| 字段 | 写什么 |
|---|---|
| `type` | 是哪一类，对应 `content/types.json`。不写就用 id 去掉末尾数字或 `_` 后面的部分，`tree2`、`tree_big` 都是 `tree` |
| `count` | 数字。好几个合成一个元素（一张涂色纸、一次点选），里面有几个就写几，最多 10；单独一个写 1，用来做对比：点到会念 "One balloon!"，不会问 "Find one balloon."，因为三个里面也有一个。同一个 `word` 要有两组以上、数目不同才会问，例如三个气球写 `"count": 3`，另外两个写 `"count": 2`："Find three balloons." `word` 写单数，复数由程序变（特别的在 `Count.swift` 里加）。不和 `size`、`also` 一起写 |
| `where` | 方位。`{"under": "table"}`：左边只能是 in、on、under，右边是那件东西的 id，它不会动、有 `word` 或 `say`；看得见放在它里面、上面、下面的东西都要写上 `where`，也别放在动物常走的地方，不然点对了会算错。同一件东西要有两种以上方位才会问，例如苹果在桌上、球在桌下："What is under the table?" |
| `earnsColors` | 涂好别的东西，它就多亮一种颜色，像彩虹王国的彩虹 |
| `visitSound` | 飞过来时有声音，像蝴蝶 |

`content/types.json` 写着每一类在哪一层（天上、地面、水里…）、是不是大块背景、没涂时的底色。新的一类先在那里加一行；没有特别之处的写 `"type": "thing"`。没见过的类型打包时会报错，不会乱猜。`count`、`where` 只能写给不会动的东西；摆的时候各组之间留开，免得两组看成一组。

## 哪些填文件就行，哪些要写代码

| 填文件就行 | 第一次要写代码，之后的世界都能用 |
|---|---|
| 新的东西、动物、词、主角、先后引导 | 新的玩法（现有喂食、看动作） |
| 教哪几级、问法、门的规则 | 语言阶梯新的一级（现有名字、动作、大小、颜色、给谁什么、形状、数字、方位） |
| 宇宙里的岛、名牌图标、没涂时的底色 | 新的小故事种类（现有搭桥、玩水、打盹、打招呼） |
| 现有四种小故事换角色、换地点 | 门的新考法 |
