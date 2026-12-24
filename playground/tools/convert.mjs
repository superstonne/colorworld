// 把 Blender 交付的 usdz 转成网页能读的 glb。
//   npm run convert                                    两个世界，各取最新的完整版本
//   npm run convert -- forest                          只转森林
//   npm run convert -- forest --version v4             指定版本（export_v4）
//   npm run convert -- forest --version v4 --actors export_v4_animals   角色从另一个导出目录拿
import { spawnSync } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const HERE = path.dirname(fileURLToPath(import.meta.url)), APP = path.dirname(HERE), ROOT = path.dirname(APP)
const WORLDS = path.join(ROOT, 'content/worlds'), OUT = path.join(APP, 'public/worlds')
const BLENDER = process.env.BLENDER || 'C:/Program Files/Blender Foundation/Blender 5.2/blender.exe'
const LOCK = path.join(os.tmpdir(), 'colorworld-build.lock') // 和 Git Bash 里的 /tmp/colorworld-build.lock 是同一个
const read = f => JSON.parse(fs.readFileSync(f, 'utf8'))
const sleep = ms => Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms)

const args = process.argv.slice(2), opt = {}
for (const k of ['version', 'actors']) {
  const i = args.indexOf('--' + k)
  if (i >= 0) opt[k] = args.splice(i, 2)[1]
}
const worlds = args.length ? args : ['forest', 'rainbow']

const manifestOf = dir => [path.join(dir, 'manifest.json'), path.join(path.dirname(dir), 'manifest.json')].find(f => fs.existsSync(f))

/** 缺了什么；空数组 = 完整。 */
function missing(dir) {
  const mf = manifestOf(dir)
  if (!mf) return ['manifest.json']
  const want = ['scene.usdz']
  for (const e of read(mf).elements) {
    if (e.kind === 'actor' && !opt.actors) want.push(e.file)
    want.push(`paint/${e.id}/lines.png`, `paint/${e.id}/regions.png`, `paint/${e.id}/camera.json`)
  }
  return want.filter(f => !fs.existsSync(path.join(dir, f)))
}

const order = v => v.replace(/^v/, '').split('_').map(Number)
function latest(blender) {
  const all = fs.readdirSync(blender).filter(n => /^export_v\d+(_\d+)?$/.test(n)).map(n => n.slice(7))
  all.sort((a, b) => { const x = order(a), y = order(b); return (y[0] - x[0]) || ((y[1] || 0) - (x[1] || 0)) })
  for (const v of all) {
    const lack = missing(path.join(blender, `export_${v}`))
    if (!lack.length) return v
    console.log(`跳过 ${v}：还缺 ${lack.slice(0, 3).join('、')}${lack.length > 3 ? ` 等 ${lack.length} 个文件` : ''}`)
  }
  throw new Error('没有完整的导出版本')
}

/** 复制一份再转：美术可能正在重新导出。复制前后大小和时间都没变才算数。 */
function snapshot(pairs) {
  const sig = () => pairs.map(([a]) => { const s = fs.statSync(a); return `${s.size}:${s.mtimeMs}` }).join()
  for (let k = 0; k < 20; k++) {
    try {
      const before = sig()
      for (const [a, b] of pairs) { fs.mkdirSync(path.dirname(b), { recursive: true }); fs.copyFileSync(a, b) }
      sleep(1500)
      if (sig() === before) return
    } catch (e) { if (e.code !== 'ENOENT') throw e }
    console.log('美术正在导出，等一下再复制…')
    sleep(8000)
  }
  throw new Error('源文件一直在变，稍后再试')
}

/** 同一时间只跑一个 Blender。 */
function locked(fn) {
  let told = false
  for (;;) {
    try { fs.mkdirSync(LOCK); break } catch (e) {
      if (e.code !== 'EEXIST') throw e
      if (!told) console.log(`等别的 Blender 任务结束（锁：${LOCK}）…`)
      told = true
      sleep(3000)
    }
  }
  try { return fn() } finally { try { fs.rmdirSync(LOCK) } catch {} }
}

for (const world of worlds) {
  const blender = path.join(WORLDS, world, 'blender'), version = opt.version || latest(blender), dir = path.join(blender, `export_${version}`)
  const lack = missing(dir)
  if (lack.length) throw new Error(`${world} ${version} 不完整，缺 ${lack.slice(0, 5).join('、')}`)
  const actorDir = opt.actors ? path.join(blender, opt.actors) : dir
  const out = path.join(OUT, `${world}-${version}`), tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'cw-play-'))
  console.log(`${world} ${version}${opt.actors ? `（角色用 ${opt.actors}）` : ''}`)
  const man = read(manifestOf(dir)), src = read(path.join(WORLDS, world, 'world.src.json'))
  // 角色的帧段、速度、位置跟着角色目录走
  if (opt.actors) {
    const other = new Map(read(manifestOf(actorDir)).elements.filter(e => e.kind === 'actor').map(e => [e.id, e]))
    man.elements = man.elements.map(e => other.get(e.id) || e)
  }
  const actors = man.elements.filter(e => e.kind === 'actor')
  const files = [[path.join(dir, 'scene.usdz'), 'scene']]
  for (const e of actors) files.push([path.join(actorDir, e.file), `actor_${e.id}`])
  const door = [path.join(dir, 'props/door.usdz'), path.join(WORLDS, 'forest/blender/export/props/door.usdz')].find(f => fs.existsSync(f))
  if (door) files.push([door, 'door'])
  // 画板比模型新：美术改了一半，贴图会对不上
  const age = f => fs.statSync(f).mtimeMs, scene = age(path.join(dir, 'scene.usdz'))
  const newer = man.elements.filter(e => e.kind !== 'actor' && age(path.join(dir, 'paint', e.id, 'lines.png')) > scene + 60000)
  if (newer.length) console.log(`  提醒：${newer.length} 个画板比 scene.usdz 新（${newer.slice(0, 4).map(e => e.id).join('、')}…），美术可能改到一半，贴图会错位，等它导出完再转一次`)
  snapshot(files.map(([a, n]) => [a, path.join(tmp, n + '.usdz')]))
  fs.rmSync(out, { recursive: true, force: true })
  fs.mkdirSync(out, { recursive: true })
  const keep = man.elements.filter(e => e.blank === 'model').map(e => `paint_${e.id}`)
  const job = path.join(tmp, 'job.json')
  fs.writeFileSync(job, JSON.stringify({ jobs: files.map(([, n]) => ({ in: path.join(tmp, n + '.usdz'), out: path.join(out, n + '.glb'), keep })) }))
  locked(() => {
    const r = spawnSync(BLENDER, ['-b', '--python-exit-code', '1', '--python', path.join(HERE, 'convert.py'), '--', job], { encoding: 'utf8', maxBuffer: 1e9 })
    fs.writeFileSync(path.join(out, 'convert.log'), (r.stdout || '') + (r.stderr || ''))
    if (r.status !== 0) throw new Error(`Blender 转换失败，看 ${path.join(out, 'convert.log')}`)
  })
  // 走路动作倍速：新版本由 poses.py 量出来，没有就用 world.src.json 里的
  const mr = path.join(blender, path.basename(actorDir).replace('export_', 'work_'), 'moverate.json')
  const rate = { ...src.moveRate, ...(fs.existsSync(mr) ? read(mr) : {}) }
  for (const e of man.elements) {
    const info = src.elements[e.id] || {}
    e.name = info.name || e.id
    e.word = info.word || info.say || null
    if (e.kind === 'actor') { e.moveRate = rate[e.id] ?? 1; e.file = `actor_${e.id}.glb` }
    const own = path.join(actorDir, 'paint', e.id)
    const p = e.kind === 'actor' && fs.existsSync(path.join(own, 'regions.png')) ? own : path.join(dir, 'paint', e.id)
    fs.mkdirSync(path.join(out, 'paint', e.id), { recursive: true })
    for (const f of ['lines.png', 'regions.png']) fs.copyFileSync(path.join(p, f), path.join(out, 'paint', e.id, f))
    e.paintCamera = read(path.join(p, 'camera.json'))
  }
  fs.writeFileSync(path.join(out, 'world.json'), JSON.stringify({ ...man, name: src.name, heroes: src.heroes, first: src.first, leads: src.leads, world, version, actorsFrom: opt.actors || null, hasDoor: !!door, converted: new Date().toISOString() }))
  fs.rmSync(tmp, { recursive: true, force: true })
  console.log(`  完成：${man.elements.length} 个元素，${actors.length} 只动物 → ${path.relative(APP, out)}`)
}

const list = fs.readdirSync(OUT).filter(d => fs.existsSync(path.join(OUT, d, 'world.json'))).map(d => {
  const w = read(path.join(OUT, d, 'world.json'))
  return { dir: d, world: w.world, name: w.name, version: w.version, actorsFrom: w.actorsFrom, converted: w.converted }
})
list.sort((a, b) => a.world.localeCompare(b.world) || b.converted.localeCompare(a.converted))
fs.writeFileSync(path.join(OUT, 'index.json'), JSON.stringify(list, null, 1))
