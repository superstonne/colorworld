# 给动物加毛

用户 2026-12-27 看过兔子、小猫、小狗的对比图，选了长毛的；同一天又认可了照样张 5 做的细毛质感，现在 25 只都是这一套。身形、骨头、动作、涂色纸都不变，旧画不用迁移。

- 做毛：`python ios/tools/fur.py 世界 [元素…]`，参数在 `ios/tools/fur.json`。读 `fine/` 里的模型（没有就读原来的），写到 `Resources/worlds/<世界>/fur/`，不动别的文件。
- 一片毛是 4 个三角形，贴着身子躺，着色器在上面画 14 根细毛、中间镂空（材质的 `opacityThreshold` 是 0.5，着色器写 `set_opacity`）。根部抄下皮肤的骨头权重和在涂色纸上的位置，所以跟着动作走，颜色就是她涂在那里的。
- iPadOS 17 不能在运行时做带骨头的网格，所以毛直接写进 usdz。画法要的数藏在贴图坐标的整数部分，见 `fur.py` 开头；App 里在 `CoatShared.h`、`Toon.metal` 的 `furGeometry`、`eyeGeometry` 拆开。
- 毛底下的皮肤用 `Coat.pelt`，颜色和毛根一样，露出来不成斑点。
- 嘴：原来印在脸上的嘴另铺一小块面，口腔上深下浅、舌头鼓起来，权重抄脸上的，跟着下巴张合。狗的鼻头另做一个鼓起来的面。
- 画法的算式有两份：`CoatShared.h` 和电脑上看样子用的 `playground/tools/fur-page.js`，要一起改。
- 毛和眼珠的材质靠颜色认（没有贴图的半红、全红），只在 `Toon.apply(to:hasFur: true)` 时认。
- 眼珠换成会反光的，闭眼时由 `eye1`、`eye2` 两根骨头收进头里。没有描边。
- 身上只印鼻子和嘴的线（`fur/<元素>.png`），贴图由 `World3D.picture` 用存着的填色和笔迹重新合成。存盘的画还是带整张线稿的那种，开关来回切都对。
- 开关：家长设置「毛茸茸的动物」（`FurryAnimals`），下次进世界时换；内存不到 3.5 GB 的 iPad 默认关。启动参数 `-furryAnimals NO`。
- 电脑上看样子：`node playground/tools/fur-look.mjs`，读的是真的 usdz。云端录像：`-demo pets-forest`，后面加 `@bald` 是不长毛的。
- 不长毛的：鱼、青蛙、海龟、小龙、恐龙、虫子、机器人这些。
