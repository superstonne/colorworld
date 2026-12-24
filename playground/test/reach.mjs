// 量每样东西实际能点中的范围：node test/reach.mjs [forest-v4_1] [mesh|box]
import { withPage } from './play.mjs'
const [dir = 'forest-v4_1', shape = 'mesh'] = process.argv.slice(2)
await withPage(`world=${dir}&seed=1&test=1`, async page => {
  const rows = await page.evaluate(async s => { const { reach } = await import('/test/reach.js'); return reach(app.world, s) }, shape)
  const all = {}, took = {}
  for (const { view, seen } of rows) for (const [id, r] of Object.entries(seen)) {
    const a = all[id] ||= { n: 0, own: 0, by: {}, worst: null }
    a.n += r.n; a.own += r.own
    for (const [k, v] of Object.entries(r.by)) { a.by[k] = (a.by[k] ?? 0) + v; took[k] = (took[k] ?? 0) + v }
    if (r.n >= 6 && (!a.worst || r.own / r.n < a.worst.p)) a.worst = { p: r.own / r.n, view }
  }
  for (const [id, a] of Object.entries(all).sort((x, y) => x[1].own / x[1].n - y[1].own / y[1].n))
    console.log(`${id.padEnd(14)} ${String(Math.round(a.own / a.n * 100)).padStart(3)}% / ${a.n}  最差 ${a.worst ? `${a.worst.view} ${Math.round(a.worst.p * 100)}%` : '-'}  被抢：${Object.entries(a.by).sort((x, y) => y[1] - x[1]).slice(0, 5).map(x => x.join(' ')).join('，')}`)
  console.log('抢走别人最多的：', Object.entries(took).sort((x, y) => y[1] - x[1]).slice(0, 14).map(x => x.join(' ')).join('，'))
}, { width: 1180, height: 820 })
