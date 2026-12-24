// 只测动物怎么过日子：node test/behave.mjs [forest-v4_1] [秒数] [calm|happy|both] [种子] [--taps]
// 加 --film：不测，录开场 10 秒，每半秒一张，拼成 test/out/opening-<世界>-<calm|happy>.png
import { spawnSync } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { APP, withPage } from './play.mjs'

const args = process.argv.slice(2).filter(a => !a.startsWith('--')), has = k => process.argv.includes(k)
const [dir = 'forest-v4_1', seconds = '60', mode = 'both', seed = '1'] = args

async function film(page) {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'colorworld-'))
  await page.evaluate(async happy => {
    if (happy) await app.world.paintAll(7)
    app.world.restart(app.world.seed)
    app.overlay.show.states = true
  }, mode === 'happy')
  for (let n = 0; n < 20; n++) {
    await page.evaluate(k => { app.step(k ? 30 : 1); app.render() }, n)
    await page.locator('#stage').screenshot({ path: path.join(tmp, `${String(n).padStart(2, '0')}.png`) })
  }
  const out = path.join(APP, 'test/out', `opening-${dir}-${mode}.png`)
  const r = spawnSync('ffmpeg', ['-y', '-loglevel', 'error', '-framerate', '1', '-i', path.join(tmp, '%02d.png'), '-vf', 'crop=in_w:in_h*0.6:0:in_h*0.36,scale=900:-1,tile=2x10', '-frames:v', '1', out], { stdio: 'inherit' })
  fs.rmSync(tmp, { recursive: true, force: true })
  console.log(r.status === 0 ? out : '拼图失败')
}

await withPage(`world=${dir}&seed=${seed}&test=1`, async (page, errors) => {
  if (has('--film')) return film(page)
  const { checks, table, measure } = await page.evaluate(async ([t, m]) => { const { behave } = await import('/test/behave.js'); return behave(app.world, t, m) }, [+seconds, mode])
  if (has('--taps')) checks.push(...await page.evaluate(async () => { const { taps } = await import('/test/taps.js'); return taps(app.world) }))
  for (const c of checks) console.log(`${c.ok ? '过  ' : '不过'} ${c.name}  ${c.note}`)
  console.table(table)
  console.log(JSON.stringify(measure, null, 1))
  if (errors.length) console.log(errors.slice(0, 5))
  process.exitCode = checks.every(c => c.ok) && !errors.length ? 0 : 1
})
