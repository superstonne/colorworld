// 只测小故事：node test/stories.mjs [世界]，大约一分钟。
import fs from 'node:fs'
import path from 'node:path'
import { APP, withPage } from './play.mjs'

const dir = process.argv[2] || JSON.parse(fs.readFileSync(path.join(APP, 'public/worlds/index.json'), 'utf8')).find(d => d.world === 'forest').dir
await withPage(`world=${dir}&seed=1&test=1&stories=1`, async (page, errors) => {
  const rows = await page.evaluate(async () => { const { stories } = await import('/test/stories.js'); return stories(app.world) })
  rows.push({ name: '没有报错', ok: !errors.length, note: [...new Set(errors)].slice(0, 4).join('；') })
  for (const r of rows) console.log(`${r.ok ? '过  ' : '不过'} ${r.name}  ${r.note}`)
  process.exitCode = rows.every(r => r.ok) ? 0 : 1
})
