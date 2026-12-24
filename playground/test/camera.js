// 在页面里跑：每个元素都走一遍「点选 → 进画板 → 不画了」和「画完 → 醒来」，
// 之后拖动、双指放大缩小、旋转，查镜头有没有跑到岛底、朝天、翻过来或钻进东西里。
import { DT } from '/src/rules.js'
import { Pose } from '/src/field.js'

const apart = (a, b) => Math.hypot(...Pose.eye(a).map((x, i) => x - Pose.eye(b)[i]))

export function cameraTour(world) {
  const w = world, bad = {}, seen = {}
  const fail = (kind, id, what) => { const l = bad[kind] ||= new Map(); if (!l.has(id)) l.set(id, what) }
  /** 停着的时候每一项都要正常；飞的途中只看镜头高度、朝向和有没有钻进去。 */
  const look = (id, when) => {
    const p = w.pose, e = Pose.eye(p), up = w.camera.matrixWorld.elements[5]
    if (!w.fly) for (const f of w.rules.faults(p, w.field)) fail('range', id, `${when}：${f}`)
    if (e[1] < 0.2 || p.pitch > -0.13 || p.pitch < -1.32) fail('range', id, `${when}途中：镜头高 ${e[1].toFixed(2)}，俯角 ${(-p.pitch * 57.3).toFixed(0)}°`)
    if (!(up > 0.2)) fail('flip', id, `${when}：画面翻了（${up.toFixed(2)}）`)
    if (w.field && w.around.room(e) < -0.12) fail('inside', id, `${when}：进到东西里 ${(-w.around.room(e)).toFixed(2)} 米`)
    seen.n = (seen.n || 0) + 1
  }
  const settle = (id, when, steps = 200) => { for (let i = 0; i < steps && w.fly; i++) { w.stepCamera(DT); look(id, when) } }
  const play = (id, when) => {
    const { w: W, h: H } = w.view, step = (name, n, act) => {
      w.grab()
      for (let i = 0; i < n; i++) { const from = w.pose; act(i); w.stepCamera(DT); if (apart(from, w.pose) > 0.5 + from.distance * 0.25) fail('jump', id, `${when}${name}跳了 ${apart(from, w.pose).toFixed(1)} 米`); look(id, when + name) }
      w.release()
      for (let i = 0; i < 20; i++) { w.stepCamera(DT); look(id, `${when}${name}松手后`) }
    }
    for (const [dx, dy] of [[60, 0], [0, 60], [-60, -60], [0, -60]]) step('拖动', 12, () => w.drag(dx, dy, DT))
    step('放大', 26, () => w.pinch(1.14, [W * 0.45, H * 0.6]))
    step('放大后拖动', 20, () => w.drag(-40, 40, DT))
    step('缩小', 40, () => w.pinch(0.88, [W * 0.6, H * 0.4]))
    step('缩小后拖动', 12, () => w.drag(50, -30, DT))
  }
  for (const e of w.pack.elements) {
    const id = e.id
    w.resetCamera()
    w.focus(id)
    settle(id, '点选')
    const kept = w.pose
    w.focus(id, true)
    settle(id, '进画板')
    w.leaveBoard()
    settle(id, '退出画板')
    if (apart(kept, w.pose) > 0.3) fail('back', id, `退出后离原来的镜头 ${apart(kept, w.pose).toFixed(1)} 米`)
    play(id, '退出后')
    // 飞到一半就进画板、又马上退出，手指还在动
    w.resetCamera()
    const far = w.pose
    w.focus(id, true)
    for (let i = 0; i < 12; i++) w.stepCamera(DT)
    w.grab()
    w.drag(30, 30, DT)
    w.release()
    w.leaveBoard()
    for (let i = 0; i < 6; i++) w.stepCamera(DT)
    settle(id, '匆忙退出')
    if (apart(far, w.pose) > 0.5) fail('back', id, `匆忙退出后离原来的镜头 ${apart(far, w.pose).toFixed(1)} 米`)
    // 画完醒来
    w.focus(id, true)
    settle(id, '再进画板')
    w.awaken(id)
    w.focus(id)
    for (let i = 0; i < 150; i++) { w.update(DT); w.stepCamera(DT); look(id, '醒来') }
    settle(id, '醒来')
    play(id, '醒来后')
  }
  w.resetCamera()
  const name = id => w.element(id).name + `（${id}）`, n = w.pack.elements.length
  const row = (title, kind, ok) => ({ name: title, ok: !bad[kind], note: bad[kind] ? [...bad[kind]].slice(0, 8).map(([id, s]) => `${name(id)}${s}`).join('；') + (bad[kind].size > 8 ? `…共 ${bad[kind].size} 个` : '') : ok })
  return [
    row('镜头不跑到岛底、岛外，俯角正常', 'range', `${n} 个元素都走了一遍画板和醒来，查了 ${seen.n} 次`),
    row('画面不会上下翻过来', 'flip', '正上方画的草地、荷叶也查了'),
    row('退出画板回到原来的镜头', 'back', '包括飞到一半就退出'),
    row('画板和醒来前后镜头不进东西里', 'inside', '拖动、放大、缩小都查了'),
    row('手势不让镜头跳动', 'jump', '每次手势挪动的距离都和远近相称'),
  ]
}
