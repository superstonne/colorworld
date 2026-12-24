// 在页面里跑：操控手感能用数字说清的部分。真正顺不顺手还是要人用手指试。
import * as THREE from 'three'
import { DT, RULES, Rng } from '/src/rules.js'
import { Pose } from '/src/field.js'
import { isBackdrop } from '/src/world.js'

const eyes = (a, b) => Math.hypot(...Pose.eye(a).map((x, i) => x - Pose.eye(b)[i]))
const wrap = a => Math.atan2(Math.sin(a), Math.cos(a))

export function feel(world) {
  const w = world, rows = [], { w: W, h: H } = w.view, home = w.rules.home
  const add = (name, bad, ok) => rows.push({ name, ok: !bad.length, note: bad.slice(0, 6).join('；') || ok })
  const run = (seconds, act) => { for (let i = 0; i < seconds / DT; i++) { act?.(i); w.stepCamera(DT) } }
  const off = () => Math.hypot(w.target.x - home.target[0], w.target.z - home.target[2])
  const drag = (dx, dy, seconds) => { w.grab(); const n = seconds / DT; run(seconds, () => w.drag(dx / n, dy / n, DT)); w.release() }
  const pinch = (factor, at, seconds) => { w.grab(); const n = seconds / DT; run(seconds, () => w.pinch(factor ** (1 / n), at)); w.release(true) }
  const ground = (x, y) => w.rules.under([x, y], 0.05, w.pose)
  const onScreen = p => w.screen(new THREE.Vector3(...p))

  // 孩子乱来 20 轮，每轮之后往外缩到头，都要回到一座完整的岛
  const lost = [], jumps = [], deep = [], stuck = [], rng = new Rng(5)
  let most = 0
  for (let round = 0; round < 60; round++) {
    for (let g = 0; g < 6; g++) {
      const watch = act => { const a = w.pose; act(); if (w.around.room(Pose.eye(w.pose)) < -0.13) deep.push(`第 ${round + 1} 轮进了 ${(-w.around.room(Pose.eye(w.pose))).toFixed(2)} 米`); const d = eyes(a, w.pose) / a.distance; most = Math.max(most, d); if (d > 0.18) jumps.push(`第 ${round + 1} 轮一帧跳了 ${(d * 100).toFixed(0)}%（${a.distance.toFixed(1)}→${w.distance.toFixed(1)} 米，俯角 ${(-a.pitch * 57.3).toFixed(0)}→${(-w.pitch * 57.3).toFixed(0)}，看着的地方挪了 ${Math.hypot(...a.target.map((v, i) => v - w.pose.target[i])).toFixed(2)}，抬高 ${w.hand.lift.toFixed(2)}）`) }
      const kind = rng.int(0, 2), at = [rng.range(0, W), rng.range(H * 0.3, H)], dx = rng.range(-14, 14), dy = rng.range(-14, 14), f = rng.range(0.96, 1.05)
      w.grab()
      for (let i = 0; i < 40; i++) watch(() => { if (kind) w.drag(dx, dy, DT); else w.pinch(f, at); w.stepCamera(DT) })
      w.release()
      for (let i = 0; i < 20; i++) watch(() => w.stepCamera(DT))
    }
    pinch(0.02, [rng.range(0, W), rng.range(0, H)], 0.6)
    run(1.6)
    if (off() > 0.05 || Math.abs(w.distance / home.distance - 1) > 0.01 || Math.abs(w.pitch - home.pitch) > 0.03) lost.push(`第 ${round + 1} 轮：离中心 ${off().toFixed(2)} 米，距离 ${w.distance.toFixed(1)}，俯角 ${(-w.pitch * 57.3).toFixed(0)}°`)
  }
  add('怎么乱拖，缩到头都是一座完整的岛', lost, '乱拖乱捏 60 轮，每轮都回到正中、俯角摆正')
  add('画面不会突然一跳', jumps, `一帧最多挪动镜头距离的 ${(most * 100).toFixed(1)}%`)

  add('镜头不钻进树和房子里', deep, '乱拖时每一帧都查了')

  // 全景时一划：前面的东西跟着手指的方向走，一划大约转半圈，来回划能回到原处
  w.resetCamera()
  const spin = [], front = ground(W / 2, H * 0.72), before = onScreen(front)
  w.grab(); run(0.3, () => w.drag(W * 0.25 / 18, 0, DT)); const after = onScreen(front)
  if (!(after.x > before.x + W * 0.08)) spin.push('往右划，前面的东西没有往右走')
  run(0.3, () => w.drag(-W * 0.25 / 18, 0, DT)); w.release(true); run(1)
  if (Math.abs(wrap(w.yaw - home.yaw)) > 0.02) spin.push(`划过去再划回来，差了 ${(wrap(w.yaw - home.yaw) * 57.3).toFixed(1)}°`)
  add('全景时划一下就转，划回来就转回来', spin, `划满屏幕宽转 ${(RULES.hand.turn * 57.3).toFixed(0)}°`)

  // 凑近后拖：手指下的地面跟着手指
  const slip = []
  let tried = 0
  for (const [x, y] of [[W * 0.5, H * 0.6], [W * 0.3, H * 0.7], [W * 0.65, H * 0.65], [W * 0.4, H * 0.75], [W * 0.55, H * 0.8], [W * 0.25, H * 0.6]]) {
    w.resetCamera()
    pinch(3.2, [x, y], 0.5)
    run(1)
    const p = ground(W / 2, H * 0.6), lift = w.hand.lift
    w.grab(); const n = 20; for (let i = 0; i < n; i++) { w.drag(-120 / n, 30 / n, DT); w.stepCamera(DT) }
    const q = onScreen(p), miss = q ? Math.hypot(q.x - (W / 2 - 120), q.y - (H * 0.6 + 30)) : 999
    w.release(true)
    if (Math.abs(w.hand.lift - lift) > 0.05) continue // 正好在绕开树，画面本来就要变
    tried++
    if (miss > 45) slip.push(`拖 124 点差了 ${miss.toFixed(0)} 点`)
  }
  add('凑近后拖动，地面跟着手指走', [...slip, ...(tried ? [] : ['没有试到'])], `试了 ${tried} 个地方`)

  // 每只动物都能捏到跟前，手指按着的地方不跑
  const zoom = []
  for (const [id, a] of Object.entries(w.actors)) {
    w.resetCamera()
    run(0.1)
    const s = w.screen(a.center)
    if (!s || w.isHidden(a)) continue
    pinch(5, [s.x, s.y], 0.8)
    run(0.1)
    const q = w.screen(a.center), d = q ? Math.hypot(q.x - s.x, q.y - s.y) : 999
    if (w.distance > home.distance * 0.25) zoom.push(`${w.element(id).name}放不大（${w.distance.toFixed(1)} 米）`)
    if (d > H * 0.22) zoom.push(`${w.element(id).name}从手指下跑开 ${d.toFixed(0)} 点`)
  }
  add('捏哪只动物就放大哪只', zoom, '看得到的动物都试了')

  // 凑近后朝四面一直拖，不能卡住
  for (const id of Object.keys(w.entities).filter(i => !isBackdrop(w.element(i)) && w.element(i).kind === 'scenery')) {
    const c = w.sizeOf(id), p = w.entities[id].getWorldPosition(new THREE.Vector3())
    if (c.y < 1 || Math.hypot(p.x, p.z) > 5) continue
    for (const [dx, dy] of [[12, 0], [-12, 0], [0, 12], [0, -12]]) {
      w.resetCamera()
      w.hand.take({ target: [p.x, 0.5, p.z], distance: 4, pitch: -0.45, yaw: 0 })
      const from = [w.target.x, w.target.z]
      w.grab(); run(0.6, () => w.drag(dx, dy, DT)); w.release(true)
      if (Math.hypot(w.target.x - from[0], w.target.z - from[1]) < 0.3) stuck.push(`${w.element(id).name}旁边拖不动`)
    }
  }
  add('树和房子旁边拖动不卡住', [...new Set(stuck)], '镜头自己抬高绕过去')

  // 松手后停得下来；回家按钮从哪都回得去
  w.resetCamera()
  drag(W * 0.5, 0, 0.12)
  const y0 = w.yaw
  run(2.5)
  const coast = Math.abs(w.yaw - y0), y1 = w.yaw
  run(0.5)
  add('甩一下会滑，然后自己停住', [...(coast < 0.1 ? ['没有滑'] : []), ...(coast > 2.2 ? [`滑了 ${(coast * 57.3).toFixed(0)}°，太多`] : []), ...(Math.abs(w.yaw - y1) > 0.01 ? ['3 秒后还在转'] : [])], `滑了 ${(coast * 57.3).toFixed(0)}°`)
  const back = []
  for (let i = 0; i < 12; i++) {
    drag(rng.range(-900, 900), rng.range(-300, 300), 0.3)
    pinch(rng.range(1.5, 8), [rng.range(W * 0.2, W * 0.8), rng.range(H * 0.4, H * 0.8)], 0.4)
    drag(rng.range(-900, 900), rng.range(-600, 600), 0.3)
    w.wholeWorld()
    run(1.2)
    if (eyes(w.pose, home) > 0.05 && Math.abs(wrap(w.yaw - home.yaw)) > 0.01) back.push(`差 ${eyes(w.pose, home).toFixed(2)} 米`)
    if (w.away) back.push('回家以后按钮还亮着')
  }
  add('回家按钮从哪都回到正面全景', back, '试了 12 个地方，1 秒内到')

  // 点偏了也算
  w.resetCamera()
  run(0.1)
  const taps = [], n = { all: 0, ok: 0 }
  for (const [id, a] of Object.entries(w.actors)) {
    const s = w.screen(a.center)
    if (!s || w.isHidden(a)) continue
    for (let k = 0; k < 8; k++) {
      const got = w.pick(s.x + Math.cos(k * Math.PI / 4) * 18, s.y + Math.sin(k * Math.PI / 4) * 18)
      n.all++
      if (got?.id === id) n.ok++
      else if (got && /^sky|^grass|^sand/.test(got.id)) taps.push(`点${w.element(id).name}旁边 18 点，点到了${got.name}`)
    }
  }
  if (n.ok / n.all < 0.8) taps.push(`只有 ${n.ok}/${n.all} 次点中`)
  let sky = 0
  for (let x = 20; x < W; x += 60) for (let y = 20; y < H; y += 60) if (/^sky/.test(w.pick(x, y)?.id ?? '')) sky++
  if (sky) taps.push(`有 ${sky} 处点到天空`)
  add('手指点偏一点也算，天空不会被误点', [...new Set(taps)], `动物旁边 18 点：${n.ok}/${n.all} 次点中；全屏 ${Math.ceil(W / 60) * Math.ceil(H / 60)} 处都没点到天空`)
  w.resetCamera()
  return rows
}
