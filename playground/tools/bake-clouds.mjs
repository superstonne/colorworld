// 提前画好一整圈的云：node tools/bake-clouds.mjs [世界] [存到哪]，存成 content/worlds/<世界>/lush-clouds.jpg 并放进 App 的内容包。
// 上半张是颜色（已乘厚度），下半张是多厚。怎么画在 clouds-page.js。
import { spawnSync } from 'node:child_process'
import fs from 'node:fs'
import path from 'node:path'
import { APP, withPage } from '../test/play.mjs'

const ROOT = path.dirname(APP), world = process.argv[2] ?? 'forest', W = 3072
const to = process.argv[3] ? [path.resolve(process.argv[3])] : [path.join(ROOT, 'content/worlds', world, 'lush-clouds.jpg'), path.join(ROOT, 'ios/ColorWorld/Resources/worlds', world, 'lush-clouds.jpg')]
await withPage('world=forest-v4_1&test=1&lush=0', async page => {
  const parts = await page.evaluate(async W => {
    const all = (await import('/tools/clouds-page.js')).drawClouds(app.renderer, W, W / 2), step = 3 << 20, list = []
    for (let i = 0; i < all.length; i += step) { let s = ''; const p = all.subarray(i, i + step); for (let k = 0; k < p.length; k += 32768) s += String.fromCharCode(...p.subarray(k, k + 32768)); list.push(btoa(s)) }
    return list
  }, W)
  const input = Buffer.concat(parts.map(p => Buffer.from(p, 'base64')))
  const p = spawnSync('ffmpeg', ['-loglevel', 'error', '-y', '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-s', `${W}x${W}`, '-i', '-', '-frames:v', '1', '-q:v', '4', to[0]], { input, maxBuffer: 1e9 })
  if (p.status) throw new Error(`存不了云图：${p.stderr}`)
  for (const f of to.slice(1)) fs.copyFileSync(to[0], f)
  console.log(to[0], (fs.statSync(to[0]).size / 1024).toFixed(0), 'KB')
})
