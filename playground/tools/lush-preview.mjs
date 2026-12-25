// 不用 iPad 先看森林新画面：node tools/lush-preview.mjs [存到哪个文件夹] [下面的参数，可以写几个]
//   nice       换成协调的那套颜色（不写是乱涂的 seed 颜色）
//   plain      全都没涂      draft  全都画了一半
//   lapse      活过来的过程连拍，并量相邻两张差多少：哪一步突然变大就是突跳
//   sky        左半边天空涂成橙红        localsea  重现云海没转正的错
//   dusk       傍晚        night  夜里
//   near       每样东西的近景
//   days       摆一排「每天的惊喜」；daysold 是换画法以前的样子
// 用 App 的 LushMath.h 和内容包数据在本机浏览器里画，和样张对照。真正的 iPad 画面仍以云端截图为准。
import fs from 'node:fs'
import path from 'node:path'
import { APP, withPage } from '../test/play.mjs'

const args = new Set(process.argv.slice(3)), out = path.resolve(process.argv[2] ?? path.join(APP, 'shots')), from = 'http://lush.local/'
const PACK = path.join(APP, '../ios/ColorWorld/Resources/worlds/forest'), at = f => path.join(PACK, f)
const FILES = { daily: path.join(APP, '../ios/ColorWorld/Resources/daily.json'), hour: path.join(APP, '../ios/ColorWorld/World/HourMath.h'), math: path.join(APP, '../ios/ColorWorld/World/LushMath.h'), plan: at('lush.json'), bin: at('lush.bin'), form: at('lush-form.bin'), clouds: at('lush-clouds.jpg'), ground: at('lush-ground.png') }
const VIEWS = [['home', null], ['water', 'water'], ['walk', 'walk'], ['left', [-90, 0]], ['right', [90, 0]], ['back', [180, 0]], ['down', [0, -28]]]
/** 元素名、凑多近（几倍大小）、转多少度、低头多少度。 */
const NEAR = [['tree1', 1.5], ['tree3', 1.5], ['apple', 1.5], ['banana', 1.5], ['cottage', 1.5], ['bridge', 1.6], ['fence', 1.6], ['stone', 2], ['leaves', 1.1, 0, -50], ['tuft1', 2], ['flower1', 2], ['mountain1', 1.3], ['sun', 1.8], ['moon', 1.8], ['star1', 2], ['cloud1', 1.6], ['river', 1.0, 0, -20], ['river', 0.9, 90, 0], ['sand', 1.1, 0, -10], ['cloudsea', 0.7, 0, 0]]
fs.mkdirSync(out, { recursive: true })
await withPage('world=forest-v4_1&seed=1&painted=1&test=1&play=1&baked=1', async (page, errors) => {
  await page.route(`${from}*`, r => r.fulfill({ body: fs.readFileSync(FILES[r.request().url().slice(from.length)]), headers: { 'access-control-allow-origin': '*' } }))
  const files = Object.fromEntries(Object.keys(FILES).map(k => [k, from + k]))
  const demo = JSON.parse(fs.readFileSync(at('lush-demo.json'), 'utf8'))
  const info = await page.evaluate(async ({ files, gifts, own, localSea, nice, plain, draft, night, glow }) => {
    const { lush } = await import('/tools/lush-page.js'), w = app.world
    w.restart?.(1); w.resetCamera(); w.place()
    if (nice) for (const [id, list] of Object.entries(nice)) {
      const p = w.papers[id], { key } = await p.regions()
      p.clear()
      for (const { at: [x, y], color } of list) p.fill(key[Math.floor(y * 1200) * 1600 + Math.floor(x * 1600)], color)
      p.commit()
    }
    if (plain) { w.clearAll(); w.place() }
    if (draft) { w.drafted = new Set(w.awake); w.awake.clear() }
    const r = await lush(w, files, 4, own, localSea, gifts)
    r.state.night.value = night; r.state.glow.value = glow
    Object.assign(window, { plan: r.plan, lushState: r.state, lushMeasure: r.measure })
    return { triangles: r.triangles, hits: r.hits }
  }, { files, gifts: args.has('daysold') ? 'old' : args.has('days') ? 'new' : null, own: args.has('sky'), localSea: args.has('localsea'), nice: args.has('nice') ? demo.nice : null, plain: args.has('plain'), draft: args.has('draft'), night: +args.has('night'), glow: +args.has('dusk') })
  console.log('新增三角形', info.triangles)
  if (args.has('near')) console.log('纹路对上几个点', JSON.stringify(info.hits))
  const save = (name, data) => fs.writeFileSync(path.join(out, `lush-${name}.png`), Buffer.from(data, 'base64'))
  const look = view => page.evaluate(view => {
    const w = app.world, unit = Math.PI / 180, v = Array.isArray(view) || !view || view.mid ? null : view === 'walk' ? plan.walk : plan.demoViews[view]
    w.fly = null
    if (v) { w.target.set(...v.target); Object.assign(w, { distance: v.distance, pitch: v.pitch, yaw: v.yaw }) } else w.resetCamera()
    if (view?.mid) { w.target.set(...view.mid); w.distance = view.far }
    if (Array.isArray(view)) {
      if (typeof view[0] === 'string') {
        const b = lushMeasure(view[0])
        w.target.set(...b.mid); w.distance = b.long * view[1]; w.yaw += (view[2] ?? 0) * unit; w.pitch += (view[3] ?? 0) * unit
      } else { w.yaw += view[0] * unit; w.pitch += view[1] * unit }
    }
    w.place(); app.render()
    return app.renderer.domElement.toDataURL('image/png').slice(22)
  }, view)
  if (args.has('lapse')) {
    // 时间匀速走（和 App 一样用 Ease.smooth），每一步画一张，和前一张比：平均差多少、差最多的那一小块（32 点见方）差多少
    for (const [name, view] of [['home', null], ['water', 'water'], ['sky', ['cloud1', 2.2]], ['sea', [0, 12]]]) {
      await look(view)
      const steps = 108, r = await page.evaluate(async ({ steps, kind }) => {
        const c = new OffscreenCanvas(1180, 820), g = c.getContext('2d', { willReadFrequently: true }), rows = [], keep = {}
        let last = null
        for (let i = 0; i <= steps; i++) {
          const t = i / steps, v = t * t * (3 - 2 * t)
          if (kind === 'rich') lushState.rich.value = 1 - v
          else Object.assign(lushState.alive, { value: v }) && (lushState.line.value = v)
          lushState.settle(); app.render()
          g.drawImage(app.renderer.domElement, 0, 0, 1180, 820)
          const d = g.getImageData(0, 0, 1180, 820).data
          if (last) {
            const cells = new Float64Array(37 * 26)
            let sum = 0
            for (let y = 0, k = 0; y < 820; y++) for (let x = 0; x < 1180; x++, k += 4) { const e = Math.abs(d[k] - last[k]) + Math.abs(d[k + 1] - last[k + 1]) + Math.abs(d[k + 2] - last[k + 2]); sum += e; cells[(y >> 5) * 37 + (x >> 5)] += e }
            let far = 0
            cells.forEach((v, n) => { if (v > cells[far]) far = n })
            rows.push([+t.toFixed(3), +(sum / 3 / 1180 / 820).toFixed(3), +(cells[far] / 3 / 1024).toFixed(1), (far % 37) * 32, Math.floor(far / 37) * 32])
          }
          last = d
          if ([0, 27, 48, 54, 59, 81, 104, 108].includes(i)) keep[i] = app.renderer.domElement.toDataURL('image/png').slice(22)
        }
        lushState.alive.value = lushState.line.value = lushState.rich.value = 1; lushState.settle()
        return { rows, keep }
      }, { steps, kind: args.has('rich') ? 'rich' : 'alive' })
      for (const [i, data] of Object.entries(r.keep)) save(`lapse-${name}-${String(i).padStart(3, '0')}`, data)
      const jumps = r.rows.map((q, i) => ({ q, more: q[2] / Math.max((r.rows[i - 1]?.[2] ?? q[2]) * 0.5 + (r.rows[i + 1]?.[2] ?? q[2]) * 0.5, 0.5) })).sort((a, b) => b.more - a.more).slice(0, 4)
      console.log(name, '每帧最大一块差', Math.max(...r.rows.map(q => q[2])), '（时间、平均差、最大一块、在哪）最像突跳的', jumps.map(j => `${j.more.toFixed(1)}倍 ${j.q}`).join(' | '), '最后五帧', r.rows.slice(-5).map(q => q.slice(1, 3)).join(' '))
    }
  } else for (const [name, view] of args.has('days') || args.has('daysold') ? [['home', null], ['days', { mid: [-0.85, 0.35, 0.5], far: 4.2 }]] : args.has('near') ? NEAR.map((v, i) => [`near${i}-${v[0]}`, v]) : VIEWS) save(name, await look(view))
  console.log('页面报错', [...new Set(errors)].map(e => e.slice(0, 1500)))
}, { width: 1180, height: 820 })
