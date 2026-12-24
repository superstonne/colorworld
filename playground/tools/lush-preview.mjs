// 不用 iPad 先看森林新画面：node tools/lush-preview.mjs [存到哪个文件夹] [sky：左半边天空涂成橙红] [localsea：重现云海没转正的错]
// 用 App 的 LushMath.h 和内容包数据在本机浏览器里画几张图（全景、水边、走进草里、左右侧、背面、低头看），和样张对照。真正的 iPad 画面仍以云端截图为准。
import fs from 'node:fs'
import path from 'node:path'
import { APP, withPage } from '../test/play.mjs'

const out = path.resolve(process.argv[2] ?? path.join(APP, 'shots')), from = 'http://lush.local/'
const PACK = path.join(APP, '../ios/ColorWorld/Resources/worlds/forest'), FILES = { math: path.join(APP, '../ios/ColorWorld/World/LushMath.h'), plan: path.join(PACK, 'lush.json'), bin: path.join(PACK, 'lush.bin'), clouds: path.join(PACK, 'lush-clouds.jpg'), ground: path.join(PACK, 'lush-ground.png') }
fs.mkdirSync(out, { recursive: true })
await withPage('world=forest-v4_1&seed=1&painted=1&test=1&play=1&baked=1', async (page, errors) => {
  await page.route(`${from}*`, r => r.fulfill({ body: fs.readFileSync(FILES[r.request().url().slice(from.length)]), headers: { 'access-control-allow-origin': '*' } }))
  const files = Object.fromEntries(Object.keys(FILES).map(k => [k, from + k]))
  const info = await page.evaluate(async files => {
    const { lush } = await import('/tools/lush-page.js'), w = app.world, own = files.own
    w.restart?.(1); w.resetCamera(); w.place()
    const r = await lush(w, files, 4, own, files.localSea)
    window.plan = r.plan
    return r.triangles
  }, { ...files, own: process.argv.includes('sky'), localSea: process.argv.includes('localsea') })
  console.log('新增三角形', info)
  for (const [name, view] of [['home', null], ['water', 'water'], ['walk', 'walk'], ['left', [-90, 0]], ['right', [90, 0]], ['back', [180, 0]], ['down', [0, -28]]]) {
    const data = await page.evaluate(view => {
      const w = app.world, unit = Math.PI / 180, v = Array.isArray(view) ? null : view === 'walk' ? plan.walk : plan.demoViews[view]
      w.fly = null
      if (v) { w.target.set(...v.target); Object.assign(w, { distance: v.distance, pitch: v.pitch, yaw: v.yaw }) } else w.resetCamera()
      if (Array.isArray(view)) { w.yaw += view[0] * unit; w.pitch += view[1] * unit }
      w.place(); app.render()
      return app.renderer.domElement.toDataURL('image/png').slice(22)
    }, view)
    fs.writeFileSync(path.join(out, `lush-${name}.png`), Buffer.from(data, 'base64'))
  }
  console.log('页面报错', [...new Set(errors)].map(e => e.slice(0, 1500)))
}, { width: 1180, height: 820 })
