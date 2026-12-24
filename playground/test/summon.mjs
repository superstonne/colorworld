// 请蝴蝶来：涂好花以后，不管大家当时站在哪，都要很快飞到、停下、看得见。node test/summon.mjs
import { withPage } from './play.mjs'

await withPage('world=forest-v4_1&seed=1&test=1&relay=1&play=1', async page => {
  const rows = await page.evaluate(async () => {
    const w = app.world, out = [], { Rng } = await import('/src/rules.js'), go = s => { for (let i = 0; i < s * 60; i++) { w.update(1 / 60); w.stepCamera(1 / 60) } }
    for (let seed = 1; seed <= 12; seed++) {
      w.clearAll(); w.resetCamera(); w.restart(seed); go(1 + seed * 0.7)
      for (const id of ['rabbit', 'flower3']) { w.relay.pause(); w.focus(id, true); go(1); await w.papers[id].auto(new Rng(seed)); w.relay.finish(id); if (id === 'rabbit') go(3 + seed % 6) }
      const a = w.actors.butterfly
      let t = 0
      while (t < 12 && !(a.home.x < 0 && a.perched)) { go(0.1); t += 0.1 }
      go(1)
      const s = w.screen(a.center)
      out.push({ seed, t: +t.toFixed(1), seen: !!s && s.x > 40 && s.x < 1140 && s.y > 40 && s.y < 780, hit: s && w.pick(s.x, s.y)?.id })
    }
    return out
  })
  for (const r of rows) console.log(r.t <= 4.5 && r.seen && r.hit === 'butterfly' ? '过  ' : (process.exitCode = 1, '不过'), JSON.stringify(r))
}, { width: 1180, height: 820 })
