// 只测手感，几十秒出结果：node test/feel.mjs [forest-v4_1]
import { withPage } from './play.mjs'
await withPage(`world=${process.argv[2] || 'forest-v4_1'}&seed=1&test=1`, async (page, errors) => {
  const rows = await page.evaluate(async () => { const { feel } = await import('/test/feel.js'); return feel(app.world) })
  for (const r of rows) console.log(`${r.ok ? '过  ' : '不过'} ${r.name}  ${r.note}`)
  if (errors.length) console.log(errors.slice(0, 5))
  process.exitCode = rows.every(r => r.ok) && !errors.length ? 0 : 1
}, { width: 1472, height: 820 })
