# ColorWorld

给 3～6 岁孩子的 iPad 和 iPhone 原生 App：孩子给一个黑白童话世界里的任何东西涂色，涂完它带着孩子画的每一笔活过来；英语在玩的过程中自然出现，通过温和的「守护者挑战」解锁下一个世界。

- 产品与开发规格：[`docs/SPEC.md`](docs/SPEC.md)
- 设计来源：和 ChatGPT 的完整设计对话，存在本机仓库旁边的 `colorworld-private/` 文件夹，不进仓库
- 内容包怎么做：[`docs/CONTENT.md`](docs/CONTENT.md)
- 加一个新世界：[`docs/NEW-WORLD.md`](docs/NEW-WORLD.md)
- 给 AI 编程助手的约束：[`AGENTS.md`](AGENTS.md)

## 文件夹里有什么

| 路径 | 是什么 |
|---|---|
| `ios/ColorWorld/Paint/` | 涂色引擎（填色、画笔、蜡笔、魔法笔、橡皮、不出线、撤销、回放），改自小画家 |
| `ios/ColorWorld/World/` | 世界：内容包读取、SpriteKit 场景、角色部件动画、把画切成部件（`Cutout.swift`） |
| `ios/ColorWorld/Language/` | 朗读（首期是系统朗读）、提示音 |
| `ios/ColorWorld/Store/` | 作品存档 |
| `ios/ColorWorld/Layout/` | 屏幕多大、界面按多大画；手机和平板的区别都从这里来 |
| `ios/ColorWorld/UI/` | 涂色画板、按钮样式（玻璃材质） |
| `ios/ColorWorld/Resources/worlds/` | 世界内容包，由工具生成，不要手改 |
| `ios/tools/build-world.py` | 美术源文件 → 内容包 |
| `ios/tools/new-world.py` | 给新世界生成内容模板 |
| `ios/tools/check-world.py` | 检查世界缺什么、写错什么，编译前也会跑 |
| `content/types.json` | 各类东西在哪一层、没涂时的底色，所有世界共用 |
| `ios/tools/placeholder-art.py` | 代码画的占位森林和兔子，正式美术到位前用 |
| `content/worlds/<世界>/source/` | 美术源文件和世界配置 |
| `.github/workflows/ios.yml` | 云端 Mac 编译、测试、截图、出未签名安装包 |

## 怎么编译

电脑是 Windows，编译交给 GitHub 的云端 Mac，只手动触发：

```
gh workflow run ios.yml                              # 打包和测试
gh workflow run ios.yml -f screens="world board awake"   # 改了界面时顺便截图
```

装到 iPad：下载 `ColorWorld-ipa` 里的未签名安装包，用 Sideloadly 签名安装（和小画家一样）。

## 改了美术以后

```
python ios/tools/build-world.py forest
```
