// 一条命令跑完：npm test                     每个世界最近转换的一版，各 3 个种子 × 3 分钟
//               npm test -- forest-v4        只测一个
//               npm test -- forest-v4 --quick 一个种子 1 分钟，不录像
// 结果在 test/out/<世界>/：report.md、截图、video.mp4
import { spawn } from 'node:child_process'
import fs from 'node:fs'
import path from 'node:path'
import { APP, withPage } from './play.mjs'
import { playByHand } from './play-by-hand.mjs'

const args = process.argv.slice(2), quick = args.includes('--quick')
const index = JSON.parse(fs.readFileSync(path.join(APP, 'public/worlds/index.json'), 'utf8'))
let dirs = args.filter(a => !a.startsWith('--'))
if (!dirs.length) dirs = [...new Map([...index].reverse().map(d => [d.world, d.dir])).values()]
const SEEDS = quick ? [1] : [1, 2, 3], SECONDS = quick ? 60 : 180, FPS = 30, CLIP = 40
let failed = 0

for (const dir of dirs) {
  const info = index.find(d => d.dir === dir)
  if (!info) throw new Error(`没有转换过 ${dir}，先跑 npm run convert`)
  const out = path.join(APP, 'test/out', dir)
  fs.rmSync(out, { recursive: true, force: true })
  fs.mkdirSync(out, { recursive: true })
  console.log(`== ${info.name} ${info.version}`)
  const rows = [], shots = []
  let table, runs = 0, loadErrors = []

  await withPage(`world=${dir}&seed=1&test=1`, async (page, errors) => {
    const shot = async (n, act) => { await page.evaluate(act); await page.evaluate(() => app.render()); await page.locator('#stage').screenshot({ path: path.join(out, n + '.png') }); shots.push(n + '.png') }
    await shot('全景-黑白', () => app.step(60))
    await page.evaluate(() => app.world.paintAll(7))
    await shot('全景-涂好', () => { app.world.restart(1); app.step(600) })
    await shot('能走的地图和路线', () => { Object.assign(app.overlay.show, { nav: true, routes: true, states: true }) })
    await page.evaluate(() => { Object.assign(app.overlay.show, { nav: false, routes: false, states: false }) })
    await shot('中景', () => { const w = app.world, a = Object.values(w.actors)[0]; w.resetCamera(); w.target.copy(a.entity.position); w.distance = 6; w.pitch = w.rig.pitchAt(6); w.lift(); w.place() })
    for (const id of await page.evaluate(() => Object.keys(app.world.actors))) {
      const f = `近景-${await page.evaluate(i => app.world.element(i).name, id)}`
      await page.evaluate(i => { app.world.visit(i, true); app.render() }, id)
      await page.locator('#stage').screenshot({ path: path.join(out, f + '.png') })
      shots.push(f + '.png')
    }
    // 规则检查
    const merged = new Map()
    for (const seed of SEEDS) {
      const r = await page.evaluate(async ([s, t]) => { const { behave } = await import('/test/behave.js'); app.world.seed = s; return behave(app.world, t) }, [seed, SECONDS])
      runs++
      table ||= r.table
      for (const c of r.checks) {
        const m = merged.get(c.name) || { name: c.name, ok: true, notes: [] }
        m.ok &&= c.ok
        m.notes.push([c.ok, `${SEEDS.length > 1 ? `种子 ${seed}：` : ''}${c.note}`])
        merged.set(c.name, m)
      }
    }
    for (const m of merged.values()) rows.push({ name: m.name, ok: m.ok, note: (m.ok ? m.notes.slice(0, 1) : m.notes.filter(n => !n[0])).map(n => n[1].replace(m.ok ? /^种子 \d+：/ : /^$/, '')).join('<br>') })
    // 镜头：每个元素都进一次画板、醒来一次
    rows.push(...await page.evaluate(async () => { const { cameraTour } = await import('/test/camera.js'); app.world.restart(1); return cameraTour(app.world) }))
    rows.push(...await page.evaluate(async () => { const { feel } = await import('/test/feel.js'); app.world.restart(1); return feel(app.world) }))
    rows.push(...await page.evaluate(async () => { const { taps } = await import('/test/taps.js'); return taps(app.world) }))
    rows.push(...await page.evaluate(async () => { const { reachable } = await import('/test/reach.js'); return reachable(app.world) }))
    // 录像：固定步长一帧一帧渲，先全景，再依次凑近每只动物
    if (!quick) {
      const ff = spawn('ffmpeg', ['-y', '-loglevel', 'error', '-f', 'image2pipe', '-framerate', String(FPS), '-c:v', 'mjpeg', '-i', '-', '-c:v', 'libx264', '-crf', '20', '-pix_fmt', 'yuv420p', '-vf', 'scale=trunc(iw/2)*2:trunc(ih/2)*2', '-movflags', '+faststart', path.join(out, 'video.mp4')], { stdio: ['pipe', 'inherit', 'inherit'] })
      const closed = new Promise((ok, no) => { ff.on('close', c => c ? no(new Error('ffmpeg 失败')) : ok()); ff.on('error', no) })
      await page.evaluate(() => { app.world.restart(1); app.world.resetCamera(); app.overlay.show.states = true })
      const ids = await page.evaluate(() => Object.keys(app.world.actors)), wide = 12, each = (CLIP - wide) / ids.length
      for (let n = 0; n < CLIP * FPS; n++) {
        const t = n / FPS, k = t < wide ? -1 : Math.min(ids.length - 1, Math.floor((t - wide) / each))
        const jpg = await page.evaluate(([id]) => {
          const w = app.world
          app.step(2)
          if (id) {
            const a = w.actors[id]
            if (app.watch !== id || w.covered(a.center, w.yaw, w.pitch, w.distance)) { app.watch = id; w.visit(id, true) }
            w.target.lerp(a.center, 0.15); w.lift(); w.place()
          }
          app.render()
          return app.renderer.domElement.toDataURL('image/jpeg', 0.88).slice(23)
        }, [k >= 0 ? ids[k] : null])
        if (!ff.stdin.write(Buffer.from(jpg, 'base64'))) await new Promise(r => ff.stdin.once('drain', r))
      }
      ff.stdin.end()
      await closed
      shots.push('video.mp4')
    }
    loadErrors = [...new Set(errors)]
  })
  rows.push({ name: '加载和运行没有报错', ok: !loadErrors.length, note: loadErrors.slice(0, 4).join('<br>') })

  const hand = await playByHand(dir, path.join(out, '真人操作'))
  const bad = rows.filter(r => !r.ok).length + hand.checks.filter(c => !c.ok).length
  failed += bad
  const mark = ok => ok ? '过' : '**不过**'
  const md = `# ${info.name} ${info.version} 自动测试

${bad ? `**${bad} 项不过。**` : '**全部通过。**'} ${new Date().toLocaleString('zh-CN')}，模型转换于 ${new Date(info.converted).toLocaleString('zh-CN')}${info.actorsFrom ? `，动物来自 ${info.actorsFrom}` : ''}。
规则检查跑了 ${runs} 个随机种子，每个 ${SECONDS} 秒，按 1/60 秒一步逐步查。同一个种子每次结果一样；要看某一处，在面板里填同样的种子点"从头再来"。

## 动物规则

| 检查 | 结果 | 说明 |
|---|---|---|
${rows.map(r => `| ${r.name} | ${mark(r.ok)} | ${r.note} |`).join('\n')}

## 每只动物（种子 ${SEEDS[0]}）

| ${Object.keys(table[0]).join(' | ')} |
|${Object.keys(table[0]).map(() => '---').join('|')}|
${table.map(r => `| ${Object.values(r).join(' | ')} |`).join('\n')}

## 真人操作（真实的鼠标、滚轮、触屏事件）

| 操作 | 结果 | 说明 |
|---|---|---|
${hand.checks.map(c => `| ${c.name} | ${mark(c.ok)} | ${c.note} |`).join('\n')}

## 图和录像

${shots.map(s => `- \`${s}\``).join('\n')}
- \`真人操作/\` 里是逐步截图

这里跑的是网页版。规则和 App 相同，但画面、手感和性能以 iPad 为准。
`
  fs.writeFileSync(path.join(out, 'report.md'), md)
  for (const r of rows) console.log(`${r.ok ? '过  ' : '不过'} ${r.name}  ${r.note.replaceAll('<br>', '\n       ')}`)
  console.log(`报告：${path.join(out, 'report.md')}`)
}
process.exitCode = failed ? 1 : 0
