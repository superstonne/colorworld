// 给世界算一张光照图：node tools/bake-light.mjs [世界 public/worlds 里的目录]，不写就算森林和彩虹王国
// 存到 content/worlds/<世界>/light.png（build-world.py 打包时会带上），并直接放进 App 的内容包。
// 模型挪了位置、换了太阳方向以后要重算。
import { spawnSync } from 'node:child_process'
import fs from 'node:fs'
import path from 'node:path'
import { APP, withPage } from '../test/play.mjs'

const ROOT = path.dirname(APP)
const [one, folder = `${one}-v4_1`] = process.argv.slice(2)
for (const [world, dir] of one ? [[one, folder]] : [['forest', 'forest-v4_1'], ['rainbow', 'rainbow-v4_1']]) {
  await withPage(`world=${dir}&seed=1&test=1&play=1`, async (page, errors) => {
    const r = await page.evaluate(async () => {
      const { bake } = await import('/src/bake.js'), t = performance.now(), { width, height, data } = bake(app.world, app.renderer)
      let s = ''
      for (let i = 0; i < data.length; i += 32768) s += String.fromCharCode(...data.subarray(i, i + 32768))
      return { width, height, data: btoa(s), ms: Math.round(performance.now() - t) }
    })
    const raw = Buffer.from(r.data, 'base64'), out = path.join(ROOT, 'content/worlds', world, 'light.png')
    const p = spawnSync('ffmpeg', ['-y', '-loglevel', 'error', '-f', 'rawvideo', '-pix_fmt', 'rgba', '-s', `${r.width}x${r.height}`, '-i', '-', '-pix_fmt', 'rgb24', '-frames:v', '1', '-update', '1', out], { input: raw, maxBuffer: 1e9 })
    if (p.status) throw new Error(p.stderr.toString())
    fs.copyFileSync(out, path.join(ROOT, 'ios/ColorWorld/Resources/worlds', world, 'light.png'))
    fs.copyFileSync(out, path.join(APP, 'public/worlds', dir, 'light.png'))
    console.log(world, `${r.width}×${r.height}`, `${r.ms} 毫秒`, `${(fs.statSync(out).size / 1024).toFixed(0)} KB`, errors)
  })
}
