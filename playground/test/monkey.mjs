// 像三岁孩子一样乱来：乱点、乱划、双指乱捏，画板里乱涂几下就点对勾，或者直接关掉。用真实的触屏事件。
// node test/monkey.mjs forest-v4_1 [分钟]。查：不报错、不卡死、随时一下就能回到完整的岛、一直有下一个可涂。
import { withPage } from './play.mjs'

const dir = process.argv[2] || 'forest-v4_1', minutes = +(process.argv[3] || 3)
let failed = 0, seed = 7
const rnd = () => (seed = (seed * 16807) % 2147483647) / 2147483647
const check = (name, ok, note = '') => { if (!ok) failed++; console.log(`${ok ? '过  ' : '不过'} ${name} ${note}`) }

await withPage(`world=${dir}&seed=3&play=1`, async (page, errors) => {
  const cdp = await page.context().newCDPSession(page)
  const touch = (type, pts) => cdp.send('Input.dispatchTouchEvent', { type, touchPoints: pts.map(([x, y], id) => ({ x, y, id })) })
  const spot = () => [40 + rnd() * 1100, 40 + rnd() * 740]
  const boarding = () => page.evaluate(() => !document.getElementById('board').hidden)
  const count = {}, slow = []
  const end = Date.now() + minutes * 60000
  let lost = 0, bad = 0, homes = 0
  while (Date.now() < end) {
    const k = rnd()
    if (await boarding()) {
      const box = await page.locator('#board canvas').boundingBox()
      for (let i = 0; i < 1 + rnd() * 4; i++) {
        await page.locator('#board [data-color]').nth(Math.floor(rnd() * 24)).tap()
        await page.touchscreen.tap(box.x + box.width * (0.25 + rnd() * 0.5), box.y + box.height * (0.2 + rnd() * 0.6))
      }
      await page.locator(rnd() < 0.8 ? '#board [data-do=done]' : '#board [data-do=cancel]').tap()
      count.画 = (count.画 || 0) + 1
    } else if (k < 0.45) { await page.touchscreen.tap(...spot()); count.点 = (count.点 || 0) + 1 }
    else if (k < 0.55) { // 听话的时候：点那个发光的
      const p = await page.evaluate(() => { const w = app.world; return w.next && w.screen(w.middle(w.next)) })
      if (p && p.x > 0 && p.y > 0 && p.x < 1180 && p.y < 820) await page.touchscreen.tap(p.x, p.y)
    } else if (k < 0.8) {
      let [x, y] = spot()
      const dx = (rnd() - 0.5) * 90, dy = (rnd() - 0.5) * 60
      await touch('touchStart', [[x, y]])
      for (let i = 0; i < 10; i++) { x += dx; y += dy; await touch('touchMove', [[x, y]]) }
      await touch('touchEnd', [])
      count.划 = (count.划 || 0) + 1
    } else {
      const [x, y] = spot(), grow = rnd() < 0.5 ? 14 : -10
      let r = grow > 0 ? 40 : 200
      await touch('touchStart', [[x - r, y], [x + r, y]])
      for (let i = 0; i < 12; i++) { r += grow; await touch('touchMove', [[x - r, y], [x + r, y]]) }
      await touch('touchEnd', [])
      count.捏 = (count.捏 || 0) + 1
    }
    await page.waitForTimeout(100 + rnd() * 1500)
    const s = await page.evaluate(() => { const w = app.world, r = w.relay; return { next: w.next, busy: !!(r.waits.length || r.flying || w.before || w.ceremony), left: w.pack.elements.length - w.awake.size, fps: app.fps, faults: w.fly || w.before ? [] : w.rules.faults(w.pose, w.field), nan: !Number.isFinite(w.distance) } })
    if (s.nan || s.faults.length) { bad++; console.log('镜头', s.faults) }
    if (s.fps < 50) slow.push(s.fps)
    if (!s.next && !s.busy && s.left > 12) lost++
    if (rnd() < 0.06 && !(await boarding())) { // 一下就回家
      await page.waitForTimeout(1500)
      if (await page.evaluate(() => document.getElementById('home').classList.contains('show')) && !(await boarding())) {
        await page.locator('#home').tap()
        await page.waitForTimeout(1300)
        homes++
        if (await page.evaluate(() => app.world.away && !app.world.before && !app.world.relay.waits.length)) { bad++; console.log('没回到家') }
      }
    }
  }
  console.log(count, `回家 ${homes} 次，涂好`, await page.evaluate(() => app.world.awake.size))
  check('镜头一直正常，点一下就能回家', !bad, `${bad} 次不对`)
  check('一直有下一个可涂', !lost, `${lost} 次没有`)
  check('不掉帧', slow.length < 5, `低于 50 帧 ${slow.length} 次 ${slow.slice(0, 8)}`)
  check('没有报错', !errors.length, [...new Set(errors)].slice(0, 4).join(' | '))
}, { width: 1180, height: 820 })
process.exitCode = failed ? 1 : 0
