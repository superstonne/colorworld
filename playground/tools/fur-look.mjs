// 看长毛的动物：node tools/fur-look.mjs <世界> <存到哪> <id,id,…> [kind=fur|now] [frames=idle,move:0.3,…（没有的动作拍开心的）] [yaw=0,90] [paint=none|half] [night=1] [far=1.5] [use=试做的 usdc 在哪个文件夹] [pack=动物是哪个世界的] [as=借哪只的位置站] [wear=tshirt,shorts]
// 直接读 App 用的 usdz（fur-dump.py 按那几帧摆好），所以这里看到的骨头、毛、眼睛就是 App 里的。涂的颜色是内容包 lush-demo.json 里协调的那套。
import fs from 'node:fs'
import path from 'node:path'
import { execFileSync } from 'node:child_process'
import { APP, withPage } from '../test/play.mjs'
const [world, out, list, ...rest] = process.argv.slice(2), opt = Object.fromEntries(rest.map(a => a.split('=')))
const PACK = path.join(APP, '../ios/ColorWorld/Resources/worlds', world), OWN = path.join(PACK, '..', opt.pack ?? world), own = f => path.join(OWN, f), W3 = path.join(APP, '../ios/ColorWorld/World'), at = f => path.join(PACK, f), kind = opt.kind ?? 'fur'
const PY = process.env.BLENDER_PYTHON ?? 'C:/Program Files/Blender Foundation/Blender 5.2/5.2/python/bin/python.exe'
const FILES = { ripple: path.join(W3, 'RippleMath.h'), daily: path.join(APP, '../ios/ColorWorld/Resources/daily.json'), hour: path.join(W3, 'HourMath.h'), math: path.join(W3, 'LushMath.h'), plan: at('lush.json'), bin: at('lush.bin'), form: at('lush-form.bin'), clouds: at('lush-clouds.jpg'), ground: at('lush-ground.png') }
const from = 'http://lush.local/', ids = list.split(','), shots = (opt.frames ?? 'idle').split(','), yaws = (opt.yaw ?? '0').split(',').map(Number), pack = JSON.parse(fs.readFileSync(own('world.json'), 'utf8'))
const SLOTS = ['top', 'bottom', 'whole', 'head', 'socks', 'shoes'], garments = opt.wear ? opt.wear.split(',') : [], worn = garments.reduce((n, g) => n | 1 << SLOTS.indexOf(pack.elements.find(e => e.id === g).wear), 0)
fs.mkdirSync(out, { recursive: true })
for (const id of ids) {
  const e = pack.elements.find(e => e.id === id), file = opt.use ? path.join(opt.use, `${id}.usdc`) : [kind === 'fur' ? `fur/${e.file}` : null, `fine/${e.file}`, e.file].filter(Boolean).map(own).find(f => fs.existsSync(f))
  const frames = shots.map(s => { const [name, t = 0] = s.split(':'), [a, b] = e.anims[name] ?? e.anims.happy; return Math.round(a + (b - a) * +t) })
  FILES[id] = path.join(out, `${id}.bin`)
  execFileSync(PY, [path.join(APP, 'tools/fur-dump.py'), file, FILES[id], ...frames.map(String)], { stdio: ['ignore', 'ignore', 'inherit'], env: { ...process.env, PYTHONDONTWRITEBYTECODE: '1' } })
  FILES[id + '@frames'] = frames
  if (kind === 'fur' && (opt.use || file.includes('fur'))) FILES['lines_' + id] = own(`fur/${id}.png`)
  if (opt.as) FILES['paper_' + id] = opt.paper
  for (const g of garments) { const f = `cloth${garments.indexOf(g)}_${id}`; FILES[f] = path.join(out, `${f}.bin`); execFileSync(PY, [path.join(APP, 'tools/fur-dump.py'), own(`wear/${id}/${g}.usdz`), FILES[f], ...frames.map(String)], { stdio: ['ignore', 'ignore', 'inherit'] }) }
}
const dir = fs.readdirSync(path.join(APP, 'public/worlds')).find(d => d.startsWith(world + '-v'))
await withPage(`world=${dir}&seed=1&painted=1&test=1&play=1&baked=1`, async (page, errors) => {
  await page.route(`${from}*`, r => r.fulfill({ body: fs.readFileSync(FILES[decodeURIComponent(r.request().url().slice(from.length))]), headers: { 'access-control-allow-origin': '*' } }))
  const demo = JSON.parse(fs.readFileSync(at('lush-demo.json'), 'utf8'))
  await page.evaluate(async ({ files, nice, ids, opt, worn }) => {
    const { lush } = await import('/tools/lush-page.js'), { wear } = await import('/tools/fur-page.js'), w = app.world
    w.restart?.(1); w.resetCamera(); w.place()
    for (const [id, l] of Object.entries(nice)) { const p = w.papers[id]; if (!p) continue; const { key } = await p.regions(); p.clear(); for (const { at: [x, y], color } of l) p.fill(key[Math.floor(y * 1200) * 1600 + Math.floor(x * 1600)], color); p.commit() }
    if (opt.paint) for (const id of ids) {
      const p = w.papers[opt.as ?? id], { list } = await p.regions(); p.clear()
      if (opt.paint === 'half') { p.fill(list[1].key, '#4aa3ff'); const g = p.brushLayer().getContext('2d'); g.lineWidth = 26; g.lineCap = 'round'; ['#ff5a5f', '#34c759', '#ffcc00'].forEach((c, i) => { g.strokeStyle = c; g.beginPath(); for (let k = 0; k <= 90; k++) g.lineTo(130 + k * 15, 250 + i * 300 + Math.sin(k * 0.5) * 90); g.stroke() }) }
      p.commit()
    }
    const r = await lush(w, files, 4); r.state.night.value = +(opt.night ?? 0)
    window.dressed = Object.fromEntries(await Promise.all(ids.map(async id => [id, await wear(w, opt.as ?? id, await (await fetch(files[id])).arrayBuffer(), files['lines_' + id] && await (await fetch(files['lines_' + id])).blob(), { worn, clothes: await Promise.all(Object.keys(files).filter(k => k.startsWith('cloth') && k.endsWith('_' + id)).map(async k => (await fetch(files[k])).arrayBuffer())), paper: files['paper_' + id] && await (await fetch(files['paper_' + id])).blob() })])))
  }, { files: Object.fromEntries(Object.keys(FILES).filter(k => !k.includes('@')).map(k => [k, from + k])), nice: demo.nice, ids, opt, worn })
  // 别的东西挡镜头，先收起来；scene=1 就留着
  if (!opt.scene) await page.evaluate(({ ids, as }) => { for (const [id, e] of Object.entries(app.world.entities ?? {})) { if (!ids.includes(id) && id !== as && !/grass|ground|sky|island|sand|hill|floor/.test(id)) e.visible = false } app.world.scene.traverse(o => { if (o.isInstancedMesh || o.geometry?.isInstancedBufferGeometry) o.visible = false }) }, { ids, as: opt.as })
  await page.evaluate(() => { app.world.resetCamera(); app.world.place(); app.render() })
  for (const id of ids) for (const [i, shot] of shots.entries()) for (const yaw of yaws) {
    const data = await page.evaluate(({ id, frame, yaw, far, pitch }) => {
      const w = app.world, d = dressed[id]
      d.show(frame); w.fly = null; w.resetCamera()
      const b = d.box; w.yaw = d.front + yaw * Math.PI / 180; w.pitch = pitch * Math.PI / 180; w.target.set(...b.mid); w.distance = b.long * far
      w.place(); app.render()
      return app.renderer.domElement.toDataURL('image/png').slice(22)
    }, { id, frame: FILES[id + '@frames'][i], yaw, far: +(opt.far ?? 2.2), pitch: +(opt.pitch ?? -14) })
    fs.writeFileSync(path.join(out, `${world}-${id}-${kind}-${shot.split(':')[0]}-${yaw}${opt.paint ? '-' + opt.paint : ''}${opt.night ? '-night' : ''}${opt.wear ? '-' + garments.join('+') : ''}.png`), Buffer.from(data, 'base64'))
  }
  if (errors.length) console.log('页面报错', [...new Set(errors)].map(e => e.slice(0, 1200)))
}, { width: +(opt.w ?? 800), height: +(opt.h ?? 700) })
for (const id of ids) for (const k of [id, ...garments.map((_, i) => `cloth${i}_${id}`)]) fs.rmSync(FILES[k])
process.exit(0)
