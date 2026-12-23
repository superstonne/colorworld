# 生命森林「全部涂好、全部活过来」预览：森林岛 + 8 只动物，按 App 的规则在家附近随机走走停停，镜头慢慢绕岛
import bpy, json, math, random, sys
from pathlib import Path
from mathutils import Vector
ROOT = Path(r"E:\small-business\colorworld")
EXP = ROOT / "content/worlds/forest/blender/export"
TEX = Path(r"E:\small-business\colorworld-private\blender-preview\tex")
pack = json.load(open(ROOT / "ios/ColorWorld/Resources/worlds/forest/world.json", encoding="utf-8"))
args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
STILL = "still" in args
FPS, SECONDS = 24, 20
N = FPS * SECONDS
sc = bpy.context.scene
sc.render.fps = FPS
sc.frame_start, sc.frame_end = 1, N
random.seed(3)

def bl(v):  # RealityKit (y 向上) → Blender (z 向上)
    return Vector((v[0], -v[2], v[1]))

def retex(obj, name):
    img = bpy.data.images.load(str(TEX / f"{name}.png"), check_existing=True)
    for slot in obj.material_slots:
        m = slot.material
        if not (m and m.use_nodes): continue
        for n in m.node_tree.nodes:
            if n.type == "TEX_IMAGE": n.image = img

# 环境元素全部涂上
for o in bpy.data.objects:
    if o.type == "MESH" and o.name.startswith("el_") and (TEX / f"{o.name[3:]}.png").exists():
        retex(o, o.name[3:])

# 云飘、树轻轻摇
for o in bpy.data.objects:
    if o.name.startswith("el_cloud"):
        base = o.location.copy()
        for f in range(1, N + 1, 12):
            o.location = base + Vector((math.sin(f / FPS * 0.4 + hash(o.name) % 7) * 0.4, 0, 0))
            o.keyframe_insert("location", frame=f)

elements = {e["id"]: e for e in pack["elements"]}
for aid in ["rabbit", "cat", "dog", "bird", "fish", "duck", "frog", "butterfly"]:
    e = elements[aid]
    before = set(bpy.data.objects)
    bpy.ops.wm.usd_import(filepath=str(EXP / "actors" / f"{aid}.usdz"))
    new = [o for o in bpy.data.objects if o not in before]
    roots = [o for o in new if o.parent is None]
    holder = bpy.data.objects.new(f"holder_{aid}", None)
    sc.collection.objects.link(holder)
    for r in roots: r.parent = holder
    s = e.get("scale") or 1.0
    holder.scale = (s, s, s)
    for o in new:
        if o.type == "MESH": retex(o, aid)
    arm = next((o for o in new if o.type == "ARMATURE"), None)
    act = arm.animation_data.action if arm and arm.animation_data else None
    # 随机走走停停（和 App 的 Actor.update 一样）
    beh = e.get("behavior")
    speed = {"fly": 0.9, "swim": 0.6, "float": 0.25, "hop": 0.55}.get(beh, 0.45)
    rate = e.get("moveRate") or 1.0
    c = e["roam"]["center"]; rad = e["roam"]["radius"]
    pos = bl(e["home"]); yaw = random.uniform(0, 6.28)
    segs = []  # (start, end, clip)
    f = 1
    while f <= N:
        a = random.uniform(0, 6.28); r = math.sqrt(random.random()) * rad
        goal = bl([c[0] + math.cos(a) * r, e["home"][1], c[2] + math.sin(a) * r])
        d = (goal - pos).length
        frames = max(1, int(d / speed * FPS))
        yaw = math.atan2(goal.y - pos.y, goal.x - pos.x)  # 模型面朝 +X
        for k in range(frames):
            p = pos.lerp(goal, k / frames)
            holder.location = p; holder.rotation_euler = (0, 0, yaw)
            holder.keyframe_insert("location", frame=f + k); holder.keyframe_insert("rotation_euler", frame=f + k)
        segs.append((f, f + frames, "move")); f += frames; pos = goal
        rest = int(random.uniform(1.5, 4) * FPS)
        holder.location = pos; holder.keyframe_insert("location", frame=f + rest)
        holder.rotation_euler = (0, 0, yaw); holder.keyframe_insert("rotation_euler", frame=f + rest)
        segs.append((f, f + rest, "idle")); f += rest
    for fc in (holder.animation_data.action.fcurves if hasattr(holder.animation_data.action, "fcurves") else []):
        for kp in fc.keyframe_points: kp.interpolation = "LINEAR"
    if act:
        clips = {"idle": (1, 69, 1.0), "move": (70, 99, rate)}
        arm.animation_data.action = None
        tracks = [arm.animation_data.nla_tracks.new(), arm.animation_data.nla_tracks.new()]
        for i, (s0, s1, clip) in enumerate(segs):
            a0, a1, sp = clips[clip]
            strip = tracks[i % 2].strips.new(f"{clip}{i}", int(s0), act)
            strip.action_frame_start, strip.action_frame_end = a0, a1
            strip.scale = 1 / sp
            strip.repeat = max(0.01, (s1 - s0) / ((a1 - a0) / sp))
            strip.extrapolation = "NOTHING"
    print("ACTOR", aid, "objs", len(new), "action", act and act.name, act and tuple(act.frame_range), "segs", len(segs))

# 镜头：从游戏默认视角出发，慢慢绕岛半圈，稍微压低
cam = bpy.data.objects.get("orbit_cam") or bpy.data.objects.new("orbit_cam", bpy.data.cameras.new("orbit_cam"))
if cam.name not in sc.collection.objects: sc.collection.objects.link(cam)
cam.data.lens = 35
sc.camera = cam
tgt = bl(pack["camera"]["target"])
for f in range(1, N + 1, 6):
    t = (f - 1) / (N - 1)
    yaw = math.radians(-90 + 120 * t)
    pitch = math.radians(40 - 8 * t)
    dist = 13.5 - 2.0 * t
    cam.location = tgt + Vector((math.cos(yaw) * math.cos(pitch), math.sin(yaw) * math.cos(pitch), math.sin(pitch))) * dist
    cam.rotation_euler = (tgt - cam.location).to_track_quat("-Z", "Y").to_euler()
    cam.keyframe_insert("location", frame=f); cam.keyframe_insert("rotation_euler", frame=f)

sc.frame_start, sc.frame_end = 1, N  # 导入 USD 会改场景帧范围，这里改回来
r = sc.render
r.resolution_x, r.resolution_y, r.resolution_percentage = 1280, 960, 100
r.image_settings.file_format = "PNG"
out = Path(r"E:\small-business\colorworld-private\blender-preview")
if STILL:
    for fr in (1, N // 2, N):
        sc.frame_set(fr)
        r.filepath = str(out / f"still_{fr:03d}.png")
        bpy.ops.render.render(write_still=True)
else:
    (out / "frames").mkdir(exist_ok=True)
    r.filepath = str(out / "frames" / "f_")
    bpy.ops.render.render(animation=True)
print("DONE")
