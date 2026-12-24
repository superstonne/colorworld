// 像人一样玩一遍：点黑白的小狗 → 油漆桶和画笔涂色 → 画好了 → 活过来 → 点它 → 滚轮放大、拖动、右键转、双指放大。
// 用真实的鼠标、滚轮和触屏事件，画面照常播放。返回检查结果和截图。
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { withPage } from './play.mjs'

export async function playByHand(dir, out) {
  fs.mkdirSync(out, { recursive: true })
  const checks = [], shots = []
  const check = (name, ok, note = '') => { checks.push({ name, ok: !!ok, note }); console.log(`${ok ? '过  ' : '不过'} ${name} ${note}`) }
  await withPage(`world=${dir}&seed=1&panel=1`, async (page, errors) => {
    const shot = async n => { const f = path.join(out, n + '.png'); await page.screenshot({ path: f }); shots.push(f) }
    const cam = () => page.evaluate(() => { const w = app.world; return { d: w.distance, pitch: w.pitch, yaw: w.yaw, x: w.target.x, z: w.target.z } })
    const where = id => page.evaluate(i => { const a = app.world.actors[i]; return app.world.screen(a.center) }, id)
    const hero = await page.evaluate(() => ['dog', 'unicorn', 'rabbit'].find(i => app.world.actors[i]))
    await page.waitForTimeout(600)
    await shot('1-打开是黑白的')

    // 镜头。动物会走，量镜头时先让世界停住
    await page.evaluate(() => { app.paused = true })
    let a = await cam(), p = await where(hero)
    await page.mouse.move(p.x, p.y)
    const near = await page.evaluate(i => Math.max(1.5, app.world.actors[i].size * 2.2), hero) // 大动物不凑那么近
    for (let i = 0; i < 14 && (await cam()).d > near; i++) { await page.mouse.wheel(0, -120); await page.waitForTimeout(16) }
    let b = await cam(), q = await where(hero)
    check('滚轮放大', b.d < a.d * 0.5, `${a.d.toFixed(1)} → ${b.d.toFixed(1)} 米`)
    check('放大时指着的东西留在鼠标下', Math.hypot(p.x - q.x, p.y - q.y) < 60, `挪了 ${Math.hypot(p.x - q.x, p.y - q.y).toFixed(0)} 像素`)
    check('越近越平视', b.pitch > a.pitch + 0.08, `俯角 ${(-a.pitch * 57.3).toFixed(0)}° → ${(-b.pitch * 57.3).toFixed(0)}°`)
    await shot('2-滚轮放大到动物')
    await page.waitForTimeout(400)
    a = await cam()
    await page.mouse.move(500, 500); await page.mouse.down(); await page.mouse.move(620, 540, { steps: 6 }); await page.mouse.up()
    b = await cam()
    check('凑近后拖动是挪着看', Math.hypot(a.x - b.x, a.z - b.z) > 0.1 && Math.abs(a.yaw - b.yaw) < 0.1)
    await page.waitForTimeout(600)
    const button = await page.locator('#home').boundingBox()
    check('离开全景时出现回家按钮', await page.evaluate(() => document.getElementById('home').classList.contains('show')) && button.width >= 60)
    await page.click('#home'); await page.waitForTimeout(1200)
    a = await cam()
    check('点回家按钮回到整个世界', a.d > 15 && Math.hypot(a.x, a.z) < 0.05 && Math.abs(a.yaw) < 0.02)
    await page.mouse.move(400, 560); await page.mouse.down(); await page.mouse.move(700, 560, { steps: 12 }); await page.mouse.up()
    const c = await cam()
    check('全景时拖动是转整个世界', Math.abs(c.yaw - a.yaw) > 0.3 && Math.hypot(c.x, c.z) < 0.1, `转了 ${(Math.abs(c.yaw - a.yaw) * 57.3).toFixed(0)}°`)
    check('拖动不会误开画板', await page.evaluate(() => document.getElementById('board').hidden))

    // 双指（触屏）
    await page.click('[data-do=far]'); await page.waitForTimeout(1100)
    const cdp = await page.context().newCDPSession(page), touch = (type, pts) => cdp.send('Input.dispatchTouchEvent', { type, touchPoints: pts.map(([x, y], id) => ({ x, y, id })) })
    a = await cam()
    await touch('touchStart', [[560, 420], [620, 420]])
    for (let i = 1; i <= 12; i++) await touch('touchMove', [[560 - i * 12, 420], [620 + i * 12, 420]])
    await touch('touchEnd', [])
    b = await cam()
    check('双指放大', b.d < a.d * 0.4, `${a.d.toFixed(1)} → ${b.d.toFixed(1)} 米`)

    // 对着又高又大的东西一直放大：镜头钻进描边壳里会整屏发黑
    const tall = await page.evaluate(() => Object.keys(app.world.entities).filter(id => { const e = app.world.element(id); if (e.kind === 'actor' || /^(sky|sun|moon|star|cloud|mountain|rainbow|balloon|kite)/.test(id)) return false; const s = app.world.sizeOf(id); return s.y > 1.2 && Math.max(s.x, s.z) < 5 }))
    const dark = []
    for (const id of tall) {
      const r = await page.evaluate(i => {
        const w = app.world
        w.resetCamera()
        w.grab()
        const s = w.sizeOf(i), e = w.entities[i], c = e.position.clone().setY(e.position.y + s.y * 0.55), p = w.screen(c)
        if (!p) return null
        let worst = 0, at = 0
        for (let k = 0; k < 30; k++) {
          w.pinch(1.12, [p.x, p.y])
          w.stepCamera(1 / 60)
          app.render()
          const g = app.renderer.getContext(), W = g.drawingBufferWidth, H = g.drawingBufferHeight, q = new Uint8Array(4)
          let n = 0
          for (let y = 1; y < 8; y++) for (let x = 1; x < 8; x++) { g.readPixels(W * x / 8, H * y / 8, 1, 1, g.RGBA, g.UNSIGNED_BYTE, q); if (q[0] + q[1] + q[2] < 110) n++ }
          if (n / 49 > worst) { worst = n / 49; at = w.distance }
        }
        w.release(true)
        return { worst, at }
      }, id)
      if (r && r.worst > 0.7) dark.push(`${await page.evaluate(i => app.world.element(i).name, id)}（${r.at.toFixed(1)} 米时 ${Math.round(r.worst * 100)}% 是黑的）`)
    }
    check('对着树和房子放大不会黑屏', !dark.length, dark.join('、'))

    // 大块背景：点一下只冒画笔，再点才进画板
    await page.click('[data-do=far]'); await page.waitForTimeout(1100)
    const lawn = await page.evaluate(() => { const w = app.world, { w: W, h: H } = w.view; for (let y = H * 0.35; y < H * 0.9; y += 12) for (let x = W * 0.25; x < W * 0.75; x += 12) { const e = w.pick(x, y); if (/^grass/.test(e?.id) && w.pick(x + 8, y)?.id === e.id) return { x, y, id: e.id } } return null })
    a = await cam()
    await page.mouse.click(lawn.x, lawn.y)
    await page.waitForTimeout(1200)
    b = await cam()
    const pen = await page.locator('#pen').boundingBox()
    check('点草地只冒出画笔，镜头不动', pen && await page.evaluate(() => document.getElementById('board').hidden) && Math.abs(a.d - b.d) < 0.01 && Math.hypot(a.x - b.x, a.z - b.z) < 0.01, pen ? `画笔 ${pen.width.toFixed(0)} 像素` : '没有画笔')
    check('画笔至少 60 像素', pen?.width >= 60 && pen?.height >= 60)
    await shot('3-点草地冒出画笔')
    await page.waitForTimeout(3300)
    check('画笔 4 秒后自己消失', await page.evaluate(() => document.getElementById('pen').hidden))
    await page.mouse.click(lawn.x, lawn.y); await page.waitForTimeout(400)
    await page.locator('#pen').click()
    await page.waitForFunction(() => !document.getElementById('board').hidden, null, { timeout: 8000 }).catch(() => {})
    check('点画笔进草地的画板', await page.evaluate(i => !document.getElementById('board').hidden && app.board.paper.id === i, lawn.id))
    await page.click('#board [data-do=cancel]'); await page.waitForTimeout(900)
    b = await cam()
    check('不画了回到原来的镜头', Math.abs(a.d - b.d) < 0.2 && Math.hypot(a.x - b.x, a.z - b.z) < 0.2, `${b.d.toFixed(1)} 米，俯角 ${(-b.pitch * 57.3).toFixed(0)}°`)

    // 涂色
    await page.evaluate(() => { app.paused = false })
    await page.click('[data-do=far]'); await page.waitForTimeout(1100)
    p = await where(hero)
    await page.mouse.click(p.x, p.y)
    await page.waitForTimeout(150)
    check('点到的东西马上亮金色光圈', await page.evaluate(() => !document.querySelector('#labels i').hidden))
    await shot('3-点到小狗')
    await page.waitForFunction(() => !document.getElementById('board').hidden, null, { timeout: 8000 }).catch(() => {})
    check('点黑白的动物打开它的画板', await page.evaluate(i => !document.getElementById('board').hidden && app.board.paper.id === i, hero))
    const box = await page.locator('#board canvas').boundingBox()
    const spots = await page.evaluate(() => { // 每个色块找一个离边远的点
      const { key, list } = app.board.paper.map, W = 1600
      return list.map(({ key: k }) => {
        let best = null
        for (let y = 20; y < 1180; y += 10) for (let x = 20; x < 1580; x += 10) {
          if (key[y * W + x] !== k) continue
          let r = 10
          while (r < 90 && [[r, 0], [-r, 0], [0, r], [0, -r]].every(([dx, dy]) => key[Math.min(1199, Math.max(0, y + dy)) * W + Math.min(1599, Math.max(0, x + dx))] === k)) r += 10
          if (!best || r > best.r) best = { x, y, r }
        }
        return best
      })
    })
    const at = s => [box.x + s.x / 1600 * box.width, box.y + s.y / 1200 * box.height]
    const colors = await page.locator('#board [data-color]').count()
    for (let i = 0; i < spots.length; i++) if (spots[i]) { await page.locator('#board [data-color]').nth((i * 3 + 1) % Math.min(colors, 10)).click(); await page.mouse.click(...at(spots[i])) }
    check('油漆桶填满每个色块', await page.evaluate(() => app.board.paper.fills.size === app.board.paper.map.list.length), `${spots.length} 块`)
    await page.click('#board [data-tool=brush]'); await page.locator('#board [data-color]').nth(0).click()
    const [x0, y0] = at(spots[0])
    await page.mouse.move(x0 - 60, y0); await page.mouse.down(); await page.mouse.move(x0 - 20, y0 - 30, { steps: 4 }); await page.mouse.move(x0 + 20, y0 + 20, { steps: 4 }); await page.mouse.move(x0 + 60, y0 - 20, { steps: 4 }); await page.mouse.up()
    check('画笔留下笔迹', await page.evaluate(() => !!app.board.paper.brush))
    await shot('3-画板')
    await page.click('#board [data-do=done]')
    await page.waitForTimeout(900)
    await shot('4-唤醒仪式')
    await page.waitForTimeout(1600)
    check('画完醒过来', await page.evaluate(i => app.world.actors[i].awake, hero))

    // 打招呼
    await page.evaluate(i => app.world.visit(i), hero); await page.waitForTimeout(900)
    p = await where(hero)
    await page.mouse.click(p.x, p.y)
    let happy = false
    for (let i = 0; i < 40 && !happy; i++) { await page.waitForTimeout(80); happy = await page.evaluate(k => app.world.actors[k].playing === 'happy', hero) }
    check('点涂好的动物会开心', happy)
    await shot('5-打招呼')

    // 一键涂好、调试显示、暂停、单步
    await page.click('[data-do=paintAll]')
    await page.waitForFunction(() => app.world.awake.size >= app.world.pack.elements.length - 1, null, { timeout: 60000 })
    check('一键全部涂好', true)
    await page.click('[data-do=far]')
    for (const k of ['routes', 'states', 'ruler']) await page.check(`[data-show=${k}]`)
    const nav = await page.evaluate(() => !!app.world.nav)
    if (nav) await page.check('[data-show=nav]')
    await page.waitForTimeout(4000)
    await shot('6-调试显示')
    await page.click('[data-do=pause]')
    const t0 = await page.evaluate(() => app.world.time); await page.waitForTimeout(400)
    const t1 = await page.evaluate(() => app.world.time)
    await page.click('[data-do=step10]')
    const t2 = await page.evaluate(() => app.world.time)
    check('暂停时世界不动，单步走 10 步', t1 === t0 && Math.abs(t2 - t1 - 10 / 60) < 1e-6)
    await page.click('[data-do=clearAll]')
    check('全部变回黑白', await page.evaluate(() => app.world.awake.size === 0))
    check('没有报错', !errors.length, [...new Set(errors)].slice(0, 3).join(' | '))
    console.log('每秒帧数', await page.evaluate(() => app.fps))
  })
  return { checks, shots }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) await playByHand(process.argv[2], process.argv[3] || 'test/out/hand')
