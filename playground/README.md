# ColorWorld 试玩版

在 Windows 浏览器里玩 ColorWorld，改完马上看到效果，还能一条命令自动测试。
只用来开发，不发布；画面、手感和性能最后以 iPad 为准。

## 怎么开

双击 `start.cmd`，会打开默认浏览器。关掉那个黑窗口就停。
第一次用要先装依赖、转模型：

```
npm install
npm run convert
```

装好以后不联网也能用。

## 用 iPad 试手感

双击 `start-ipad.cmd`，在 iPad 的 Safari 里打开窗口里显示的网址，不用装 App。电脑和 iPad 要连同一个 Wi-Fi。

## 怎么玩

| 操作 | 鼠标 | 触屏 |
|---|---|---|
| 看全景时转整个世界，凑近后挪着看 | 拖动 | 单指拖动 |
| 放大缩小（指哪放大哪，缩到头是完整的岛） | 滚轮 | 双指 |
| 回到正面全景 | 左下角小房子 | 同左 |
| 涂天空 | 右下角的云 | 同左 |
| 涂色 | 点黑白的东西，等一下自己进画板 | 同左 |
| 涂草地、河这些大块背景 | 点一下冒出小画笔，再点画笔 | 同左 |
| 打招呼 | 点涂好的动物 | 同左 |

右边面板能一键全部涂好、暂停、单步、调倍速、跳到某只动物跟前，还能显示能走的地图、路线、动物状态和尺寸。
**同一个种子每次结果一样**：看到奇怪的地方，记下种子，点"从头再来"就能重现。

## 小故事

涂好的动物会自己凑在一起演一小段：排队过桥、玩水、树下打盹、互相问好。演完歇一会儿换下一个，不连着重复；刚涂好桥、河或树，下一个就演跟它有关的。
随时可以点它们、重新涂或清空，故事会自己接着演或者散场。右边面板的「小故事」一排按钮可以马上看某一个。

- 谁来演、站哪里写在 `content/worlds/<世界>/stories.json`，没有这个文件的世界就没有小故事。
- 怎么演写在 `src/stories.js`，每只动物一串步骤，方便以后搬到 Swift。App 里的在 `ios/ColorWorld/World/Stories.swift`，数字两边一致。

## 美术更新以后

```
npm run convert                          两个世界，各取编号最大的完整版本
npm run convert -- forest --version v4   只转森林第 4 版
npm run convert -- forest --version v4 --actors export_v4_animals   动物从另一个导出目录拿
```

转完刷新网页，在面板最上面选版本。它会先复制再转，不改 `content` 里的东西；和别的 Blender 任务排队用同一把锁（临时目录里的 `colorworld-build.lock`）。
如果提示"画板比 scene.usdz 新"，说明美术改到一半，贴图会错位，等导出完再转一次。

## 自动测试

```
npm test                        每个世界最近转换的一版，3 个种子各 3 分钟，加录像
npm test -- forest-v4 --quick   只测一个，一个种子 1 分钟，不录像
```

需要本机有 Chrome；录像还要 ffmpeg。结果在 `test/out/<世界>/`：`report.md`、截图、`video.mp4`。
检查四类：

- **动物规则**：不进障碍和水、不重叠、不瞬移、转身不超速、不在半空站着、每次出门走满一轮动作、不发呆、脚底不打滑。标准写在 `test/behave.js` 开头的 `LIMITS`。
- **镜头**：每个元素都走一遍点选 → 进画板 → 不画了，和画完 → 醒来，再拖动、缩放、旋转。镜头不能到岛底和岛外、不能翻、不能进东西里，退出画板要回到原来的位置。在 `test/camera.js`。
- **手感**：乱拖 60 轮后缩到头都是完整的岛、画面不跳、不卡在树旁、东西跟手指走、点偏了也算、天空不误点。在 `test/feel.js`，单独跑用 `node test/feel.mjs`，几秒钟。
- **点选**：点飞着的鸟会先回应、落下来才开心；大块背景认得对；点到的东西会弹一下。在 `test/taps.js`。没有东西的点选范围盖住别的东西，小东西点偏一点也算：在 `test/reach.js`；想看每样东西被谁抢走，用 `node test/reach.mjs forest-v4_1`（加 `box` 是 App 以前方盒子的样子）。
- **小故事**：每个都演得完、不重叠、不瞬移、不下水，演的时候点得中，重新涂和清空不会卡住。单独跑 `node test/stories.mjs`，约半分钟；其他测试默认不演小故事，网址加 `&stories=1` 才演。
- **真人操作**：用真实的鼠标、滚轮、触屏事件，从点黑白动物、涂色、醒来到打招呼走一遍。

## 哪些是从 App 移植的

两边改动要同步。先在这里调到满意，再把同样的数字改回 Swift。

| 这里 | App（`ios/ColorWorld/World/`） |
|---|---|
| `src/rules.js` 所有数字 | 各文件里的对应数字，注释写了位置 |
| `src/nav.js` 寻路、挑目的地、飞行高度、镜头俯角 | `Nav.swift` |
| `src/actor.js` 动物行为 | `Actor.swift` |
| `src/field.js` 镜头不进东西里（离表面多远、贴着滑、换角度、绕着飞） | `CameraField.swift`，用它的是 `World3D.swift` |
| `src/camera.js` 镜头的正常范围、拖动缩放、凑近元素、进出画板 | `CameraDriver.swift` |
| `src/world.js` 点选、唤醒、把镜头用起来 | `World3D.swift`、`WorldView.swift` |
| `src/toon.js` 明暗、描边 | `Toon.metal`、`Toon.swift` |

移植对照的是 2026-12-23 08:40 的 Swift 代码。

## 和真 App 不一样的地方

- 画板是简化版：只有油漆桶、画笔、橡皮，没有魔法笔、蜡笔、声音和 3D 小预览。
- 唤醒仪式简化了：浮起、开心、落地都有，没有颜色一圈圈晕开和星光。
- 没有语音、英语挑战、宝石玩法、进度和解锁。守护者之门可以在面板里显示，点了没反应。
- 没涂过的小东西不会轮流鼓一下提示孩子。
- 天空不加明暗，按 Blender 预览的样子画。
- 画的东西不保存，刷新就没了。
- 每 1/60 秒固定走一步；App 跟着屏幕刷新率走。
- 性能不能拿来判断 iPad 流不流畅。

## 文件

```
start.cmd            双击启动
tools/start.mjs      启动
tools/convert.mjs    usdz → glb（调 Blender 跑 convert.py）
src/                 试玩版代码，main.js 是入口
test/run.mjs         自动测试；behave.js 动物规则；camera.js 镜头；taps.js 点选；play-by-hand.mjs 真人操作
public/worlds/       转换出来的模型（不进 git）
```
