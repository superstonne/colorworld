# Blender 素材交付契约

给在 Blender 里做 ColorWorld 3D 素材的人（Codex + blender-mcp）。App 和打包工具只认这里写的格式。先读 `docs/SPEC.md` 第 2、3.2、8 节。

## 1. 核心原理：视角投影贴图

孩子在一张 4:3 的平面画板上涂色，涂好的整张图直接作为模型的贴图。为此每个可涂元素都要有：

- 一台**涂色相机**：正交相机，画面 4:3，从最能认出这个东西的角度拍它（兔子侧面、草地俯视、树正面）。
- 一套名为 `paint` 的 **UV**：模型每个顶点的 UV = 它在涂色相机画面里的归一化位置（`bpy_extras.object_utils.world_to_camera_view` 的 x、y）。**按整个相机画面映射，不要按模型包围盒缩放。** 用下面的脚本生成，不要手展。
- 从同一台相机渲染的**描边图**和**色块图**（见第 4 节），像素和 UV 完全对齐。

```python
import bpy, bmesh
from bpy_extras.object_utils import world_to_camera_view

def project_paint_uv(obj, cam):
    """按涂色相机给 obj 生成 UV「paint」。obj 必须已经应用了修改器（或在导出前评估）。"""
    scene = bpy.context.scene
    me = obj.data
    uv = me.uv_layers.get("paint") or me.uv_layers.new(name="paint")
    mw = obj.matrix_world
    for loop in me.loops:
        co = world_to_camera_view(scene, cam, mw @ me.vertices[loop.vertex_index].co)
        uv.data[loop.index].uv = (co.x, co.y)
```

角色带骨骼动画时，UV 按**静止姿态（rest pose）**投影，动起来时贴图跟着网格走。

## 2. 单位与坐标

- Blender 里 1 单位 = 1 米，Z 向上。整座岛直径 10–14 米；兔子身高约 0.5 米，其余按真实比例夸张可爱化。
- manifest 里的位置写 **RealityKit 坐标**：Y 向上、米。换算：`(x, y, z)_RK = (x_b, z_b, -y_b)`。

## 3. 模型

- 风格统一、圆润、低到中等面数（一个角色 ≤ 8k 三角面，整个世界在画面里 ≤ 30 万）。
- 每个可涂元素一个材质 `paint_<元素id>`：Principled BSDF，Base Color 接一张贴图（用 UV `paint`），贴图文件名 `paint_<元素id>.png`。导出时这张贴图是「白底 + 墨线」的黑白状态（打包工具生成，见 5 节），App 运行时换成孩子的画。
- 不可涂的东西（石子、小装饰）用普通材质，放在 `scene.usdz` 里。
- 眼睛、鼻子这类比手指还小的细节：画成墨线/墨点的一部分（在描边图里是黑色），不做成色块。

### 角色

- 一个角色一个文件：网格 + 骨架（≤ 40 根骨头），朝向 +X（Blender 里面朝 +X 侧，涂色相机从 -Y 看它的左侧面）。
- 动作都放在同一条时间轴上，24 fps，帧段写进 manifest：
  - `idle`：原地呼吸、抖耳朵，可循环，2–3 秒
  - `move`：一个移动周期（跳一下 / 走两步 / 扇翅膀 / 摆尾），可循环，原地做（位移由 App 控制）
  - `happy`：被点到时开心的一下，1–1.5 秒
- 动画不改变贴图，只动骨骼。

## 4. 每个可涂元素的渲染

从它的涂色相机渲染，**1600×1200**：

| 文件 | 内容 | 要求 |
|---|---|---|
| `lines.png` | 描边 | 透明底，墨线 `#1c1c1e`，线宽约 5 px；轮廓 + 色块之间的分界都要有线；**线条必须闭合**，每个色块被线完整围住 |
| `regions.png` | 色块图 | 每个可涂色块一种纯色（自发光、无抗锯齿、无光照，Filter Size 0），元素外面纯黑 `#000000`；同一色块颜色完全一致 |
| `camera.json` | 涂色相机 | `{"position": [x,y,z], "lookAt": [x,y,z], "up": [0,1,0], "orthoHeight": 米}`，RealityKit 坐标；App 进画板前镜头会飞到这里 |

色块怎么分：按孩子会想分开涂的部位分，例如兔子 = 身体、肚皮、头、两只耳朵（外侧）、耳朵内侧、尾巴、四只脚；树 = 树冠、树干。一个色块在 1600×1200 上不小于 80 像素，最好大于手指（约 40×40 像素）。

## 5. 交付目录

```
content/worlds/<世界>/blender/
├── <世界>.blend
├── manifest.json
└── export/
    ├── scene.usdz              整座岛：所有环境元素（各自是独立的实体，名字 el_<元素id>）+ 不可涂的布景 + 灯光
    ├── actors/<角色id>.usdz    每个角色一个
    └── paint/<元素id>/         lines.png、regions.png、camera.json
```

`manifest.json`：

```json
{
 "id": "forest", "version": 1,
 "camera": {"target": [0, 0, 0], "distance": 14, "pitch": -45, "yaw": 30},
 "door": [3.2, 0, 1.5],
 "elements": [
  {"id": "river", "kind": "scenery", "entity": "el_river", "motion": "flow"},
  {"id": "tree1", "kind": "scenery", "entity": "el_tree1", "motion": "sway"},
  {"id": "rabbit", "kind": "actor", "file": "actors/rabbit.usdz",
   "home": [1.0, 0, 2.0], "roam": {"center": [1, 0, 2], "radius": 2.5},
   "behavior": "hop", "anims": {"idle": [1, 60], "move": [70, 90], "happy": [100, 130]}}
 ]
}
```

词（word/say）、中文名不在这里写，打包工具从 `world.src.json` 合并进来。

## 6. 打包工具会检查

- 每个可涂元素：三张渲染都在、1600×1200；`regions.png` 里每种颜色的块不小于 80 像素；描边把每个色块围住（色块图的边界上都有线）。
- 贴图对齐：随机取模型顶点，用 `paint` UV 采样 `regions.png`，必须落在这个元素的色块里（容差 3 像素）。
- USDZ 能被 RealityKit 读：材质名、实体名、动画帧段齐全。

不通过的元素整份不打包，并说明原因。
