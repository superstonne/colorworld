// 接力这一段，按固定步长走一遍并截图：node test/relay.mjs forest-v4_1 [涂几个]
// 照孩子的路走：打开 → 涂第一个 → 跟着接力涂下一个……，量每一棒用了几秒、下一个看不看得见。
import fs from 'node:fs'
import path from 'node:path'
import { APP, withPage } from './play.mjs'

const dir = process.argv[2] || 'forest-v4_1', most = +(process.argv[3] || 3), out = path.join(APP, 'test/out', dir, '接力')
fs.rmSync(out, { recursive: true, force: true })
fs.mkdirSync(out, { recursive: true })
let failed = 0
const check = (name, ok, note = '') => { if (!ok) failed++; console.log(`${ok ? '过  ' : '不过'} ${name} ${note}`) }

await withPage(`world=${dir}&seed=1&test=1&relay=1&play=1`, async (page, errors) => {
  const shot = async n => { await page.evaluate(() => app.render()); await page.screenshot({ path: path.join(out, `${n}.jpg`), type: 'jpeg', quality: 80 }) }
  // 走 s 秒，每 0.5 秒一张图
  const run = async (tag, s) => {
    for (let k = 0; k < s * 2; k++) {
      await page.evaluate(() => { for (let i = 0; i < 30; i++) { app.world.update(1 / 60); app.world.stepCamera(1 / 60) } })
      await shot(`${tag}-${((k + 1) / 2).toFixed(1)}s`)
    }
  }
  await run('0-打开', 1)
  check('一打开就只请一个', await page.evaluate(() => !!app.world.next))
  const done = []
  const big = new Set(await page.evaluate(() => { const w = app.world; return w.pack.elements.filter(e => e.kind === 'scenery' && !w.isSmall(e)).map(e => e.id) })) // 大东西中间常常是空的，不查点中
  for (let n = 1; n <= most; n++) {
    const id = await page.evaluate(() => app.world.next)
    if (!id) break
    const seen = await page.evaluate(i => { const w = app.world, s = w.screen(w.middle(i)); return s && { ...s, w: w.view.w, h: w.view.h, pick: w.pick(s.x, s.y)?.id } }, id)
    check(`第 ${n} 个（${id}）在画面里，点它的中间就点中`, seen && seen.x > 40 && seen.x < seen.w - 40 && seen.y > 40 && seen.y < seen.h - 40 && (seen.pick === id || big.has(id)), JSON.stringify(seen))
    await page.evaluate(async ([i, n]) => {
      const w = app.world, { Rng } = await import('/src/rules.js')
      w.relay.pause()
      w.focus(i, true)
      for (let k = 0; k < 60; k++) { w.update(1 / 60); w.stepCamera(1 / 60) }
      await w.papers[i].auto(new Rng(n * 77 + 5))
      w.relay.finish(i)
    }, [id, n])
    const from = await page.evaluate(() => app.world.time)
    let called = null
    const rests = n % 4 === 0 // 每 4 个歇一口气，要等久一点
    for (let k = 0; k < (rests ? 30 : 16); k++) {
      await page.evaluate(() => { for (let i = 0; i < 30; i++) { app.world.update(1 / 60); app.world.stepCamera(1 / 60) } })
      await shot(`${n}-${id}-${((k + 1) / 2).toFixed(1)}s`)
      const s = await page.evaluate(() => ({ next: app.world.next, t: app.world.time }))
      if (!called && s.next) called = s.t - from
      if (k === 2) { // 活过来那一刻：自己涂的那个要看得见、不被挡住、不能太小
        const v = await page.evaluate(i => { const w = app.world, s = w.screen(w.middle(i)), c = w.circle(i); if (!s) return { ok: false }; const hit = w.pick(s.x, s.y)?.id; return { ok: s.x > 0 && s.y > 0 && s.x < w.view.w && s.y < w.view.h && c.r > 45, hit, x: Math.round(s.x), y: Math.round(s.y), r: Math.round(c.r) } }, id)
        check(`${id} 活过来时看得清`, v.ok && (v.hit === id || big.has(id)), JSON.stringify(v))
      }
    }
    done.push(id)
    check(`涂好 ${id} 之后回到了看得见整个世界的地方`, await page.evaluate(() => !app.world.away))
    check(`涂好 ${id} 后 ${rests ? 15 : 4} 秒内请出下一个`, called != null && called <= (rests ? 15 : 4), called?.toFixed(1))
  }
  console.log('顺序：' + done.join(' → '))
  await page.evaluate(() => { for (let i = 0; i < 360; i++) { app.world.update(1 / 60); app.world.stepCamera(1 / 60) } })
  await shot('9-停着不动')
  check('停着不动会伸出小手', await page.evaluate(() => app.world.relay.hint || !app.world.next))
  check('没有报错', !errors.length, [...new Set(errors)].slice(0, 3).join(' | '))
}, { width: 1180, height: 820 })
process.exitCode = failed ? 1 : 0
