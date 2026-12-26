// 在浏览器里用 App 的画法（ios/ColorWorld/World/LushMath.h 原文）和 App 的数据（lush.json、lush.bin）画森林新画面。
// 每样涂好的东西共用四个数：alive 活过来几成，line 描边变细几成，rich 完整画法几成，old 旧画还剩几成；改了它们再画一次，就是过渡中间的样子。
// 由 tools/lush-preview.mjs 打开；着色器外面那一层照 Lush.metal 抄，改了那边这里要跟着改。
import * as THREE from 'three'
import { volume, field } from '/src/toon.js'
import { VOLUME as V } from '/src/volume.js'
import { days } from './lush-days.js'

const text = u => fetch(u).then(r => { if (!r.ok) throw new Error(u); return r.text() })
const g3 = a => `vec3(${a.map(v => v.toFixed(4)).join(', ')})`
const FEET = 8

/** 和 LushMesh.swift 的 LushNet.rounder 一样：每个三角形分成 4 个，新的点顺着弧度鼓出去。 */
function rounder(old) {
  const at = name => { const a = old.attributes[name]; return Array.from({ length: a.count }, (_, i) => new THREE.Vector3().fromBufferAttribute(a, i)) }
  const P = at('position'), N = at('normal'), I = old.index.array, known = new Map(), out = []
  const middle = (a, b) => {
    const key = a < b ? `${a},${b}` : `${b},${a}`
    if (!known.has(key)) {
      const half = P[a].clone().add(P[b]).multiplyScalar(0.5), up = N[a].clone().multiplyScalar(P[a].clone().sub(half).dot(N[a])).addScaledVector(N[b], P[b].clone().sub(half).dot(N[b])).multiplyScalar(0.25)
      const n = N[a].clone().add(N[b])
      known.set(key, P.length); P.push(half.add(up)); N.push(n.length() > 1e-4 ? n.normalize() : N[a].clone())
    }
    return known.get(key)
  }
  for (let i = 0; i < I.length; i += 3) { const [a, b, c] = I.subarray(i, i + 3), x = middle(a, b), y = middle(b, c), z = middle(c, a); out.push(a, x, z, x, b, y, z, y, c, x, y, z) }
  const g = new THREE.BufferGeometry()
  g.setAttribute('position', new THREE.Float32BufferAttribute(P.flatMap(p => p.toArray()), 3))
  g.setAttribute('normal', new THREE.Float32BufferAttribute(N.flatMap(p => p.toArray()), 3))
  g.setAttribute('uv', new THREE.Float32BufferAttribute(N.flatMap(n => [n.y, 0]), 2))
  g.setIndex(out)
  return g
}

/** skyInk：假装她把左边半片天涂成了橙红色。 */
export async function lush(world, files, clock = 4, skyInk = false, localSea = false, gifts = null) {
  // 晕开：ripple 是中心和第几步，told 是记号（0 没有在换，1 正在晕开），和 ToonShared.h 的 toonMelt 一样
  const melts = {}, ripple = { value: new THREE.Vector3(0.5, 0.5, 0) }
  for (const id of Object.keys(world.papers)) melts[id] = { was: { value: null }, told: { value: 0 } }
  const state = { alive: { value: 1 }, line: { value: 1 }, rich: { value: 1 }, still: { value: 0 } }
  const math = (await text(files.math)).replace(/^\s*#(ifndef|define|endif).*$/gm, '').replace(/\bstatic /g, '')
    .replace(/float([234])\b/g, 'vec$1').replace(/\batan2\(/g, 'atan(')
  const clean = t => t.replace(/^\s*#(ifndef|define|endif).*$/gm, '').replace(/\bstatic /g, '').replace(/float([234])\b/g, 'vec$1')
  const MELT = `uniform sampler2D was; uniform float told; uniform vec3 ripple;
${clean(await text(files.ripple))}
vec3 melt(vec3 now, vec3 old, vec2 at) { return told < 0.75 ? now : mix(old, now, rippleShare(at, ripple)); }
`
  const plan = JSON.parse(await text(files.plan)), bin = new Uint8Array(await fetch(files.bin).then(r => r.arrayBuffer()))
  const form = new DataView(await fetch(files.form).then(r => r.arrayBuffer()))
  const P = plan.shorePixels, shore = new THREE.DataTexture(bin.slice(0, P * P), P, P, THREE.RedFormat)
  Object.assign(shore, { minFilter: THREE.LinearFilter, magFilter: THREE.LinearFilter, unpackAlignment: 1, needsUpdate: true })
  const ground = new THREE.Texture(await createImageBitmap(await fetch(files.ground).then(r => r.blob())))
  Object.assign(ground, { flipY: false, generateMipmaps: false, minFilter: THREE.LinearFilter, magFilter: THREE.LinearFilter, needsUpdate: true })
  const image = await createImageBitmap(await fetch(files.clouds).then(r => r.blob())), c = new OffscreenCanvas(image.width, image.height), p = c.getContext('2d', { willReadFrequently: true })
  p.drawImage(image, 0, 0)
  const all = p.getImageData(0, 0, image.width, image.height).data, half = all.length / 2, rgba = all.slice(0, half)
  for (let i = 3; i < half; i += 4) rgba[i] = all[half + i - 2]
  const clouds = new THREE.DataTexture(rgba, image.width, image.height / 2)
  Object.assign(clouds, { minFilter: THREE.LinearFilter, magFilter: THREE.LinearFilter, wrapS: THREE.RepeatWrapping, needsUpdate: true })

  const feet = [], talls = [], swims = [], swimmers = Object.keys(world.actors).filter(id => ['swim', 'float'].includes(world.actors[id].element?.behavior ?? world.entities[id].userData.element.behavior))
  for (const id of Object.keys(world.actors).sort().slice(0, FEET)) {
    const a = world.actors[id], s = new THREE.Box3().setFromObject(a.entity).getSize(new THREE.Vector3())
    feet.push(new THREE.Vector4(...a.entity.position.toArray(), Math.max(Math.max(s.x, s.z) / 2, 0.06)))
    talls.push(s.y)
    swims.push(swimmers.includes(id) ? 1 : 0)
  }
  while (feet.length < FEET) { feet.push(new THREE.Vector4(0, -99, 0, 0.06)); talls.push(0); swims.push(0) }
  const shared = { volume, field, clouds: { value: clouds }, shore: { value: shore }, ground: { value: ground }, swims: { value: swims }, feet: { value: feet }, talls: { value: talls }, clock: { value: clock }, alive: state.alive, rich: state.rich }
  const head = `precision highp float;
uniform sampler2D volume, clouds, shore, map; uniform sampler2D ground; uniform vec4 feet[${FEET}]; uniform float talls[${FEET}], swims[${FEET}]; uniform float clock, alive, rich;
${math}
vec2 stored(vec3 p) {
  const vec3 res = ${g3(V.res)}; const vec2 tiles = vec2(${V.tiles.map(v => v.toFixed(1))});
  vec3 q = (p - ${g3(V.origin)}) / ${g3(V.size)} * res;
  if (any(lessThan(q, vec3(0.0))) || any(greaterThan(q, res))) return vec2(1.0);
  vec2 cell = clamp(q.xz, vec2(0.5), res.xz - 0.5);
  float y = clamp(q.y - 0.5, 0.0, res.y - 1.0), low = floor(y), high = min(low + 1.0, res.y - 1.0);
  vec2 a = textureLod(volume, (vec2(mod(low, tiles.x), floor(low / tiles.x)) * res.xz + cell) / (tiles * res.xz), 0.0).rg;
  vec2 b = textureLod(volume, (vec2(mod(high, tiles.x), floor(high / tiles.x)) * res.xz + cell) / (tiles * res.xz), 0.0).rg;
  return mix(a, b, y - low);
}
vec2 lightAt(vec3 p) { vec2 l = stored(p); return vec2(smoothstep(0.08, 0.92, l.x), min(l.y / 0.72, 1.0)); }
vec4 groundIn(vec3 p) { vec2 q = p.xz / 15.0 + 0.5; return vec4(textureLod(shore, q, 0.0).r, textureLod(ground, q, 0.0).rgb); }
vec4 cloudIn(vec3 d) { return textureLod(clouds, lushCloudSpot(d, clock), 0.0); }
vec3 tintIn(vec2 q) { return textureLod(clouds, q, 0.0).rgb; }
`
  // ---- 草、花、叶 ----
  const BODY = {
    grass: `vec3 w = lushWind(root, clock, rich), push = vec3(0.0); float shade = 0.0;
      for (int i = 0; i < ${FEET}; i++) { vec4 o = lushPush(root, feet[i], talls[i]) * rich; push += o.xyz; shade = max(shade, o.w); }
      vec3 at = lushBlade(root, size, seed, part, shape, lushGrassUp(root, seed, alive), w, push, lushBladeWidth(root, cameraPosition), extra > 0.5 ? side.xz : vec2(0.0));
      vec4 g = groundIn(root); vec2 l = vec2(g.z, min(g.y / 0.86, 1.0));
      tint = lushBladeColor(paint(2.0), root, lushBladeShade(seed, part), shape.y, l.x * (1.0 - shade * 0.85), l.y, w.y);`,
    bloom: `float up = alive, shade = 0.0;
      for (int i = 0; i < ${FEET}; i++) { up *= lushMakeWay(root, feet[i], cameraPosition); shade = max(shade, lushPush(root, feet[i], talls[i]).w); }
      vec3 at = lushBloom(root, size, seed, part, shape, up, lushWind(root, clock, rich));
      vec2 l = vec2(groundIn(root).z, 1.0);
      tint = lushBloomColor(paint(1.0), part, shape, l.x * (1.0 - shade * 0.85));`,
    leaf: `vec3 n = normalize(side); float turn = extra < 0.5 ? -1.0 : (extra - 1.0) / 254.0; vec3 at = lushLeaf(root, n, size, seed, shape, alive, lushWind(root, clock, rich), clock, turn);
      vec2 l = lightAt(root + n * 0.14); tint = lushLeafColor(paint(1.0), n, seed, shape.y, l.x, l.y, turn);`,
  }
  const SHAPE = { grass: [[], []], bloom: [[], []], leaf: [[[0, 0, 0], [-0.34, 0.45, 0], [0.34, 0.45, 0], [0, 1, 0]], [0, 1, 3, 0, 3, 2]] }
  const add = (k, pts, part, idx) => { const f = SHAPE[k][0].length; SHAPE[k][0].push(...pts.map(([x, y]) => [x, y, part])); SHAPE[k][1].push(...idx.map(i => i + f)) }
  for (let b = 0; b < 5; b++) add('grass', [[-1, 0], [1, 0], [-0.75, 0.5], [0.75, 0.5], [0, 1]], b, [0, 1, 2, 2, 1, 3, 2, 3, 4])
  for (let k = 0; k < 5; k++) { const a = k / 5 * 2 * Math.PI, q = (r, d) => [Math.cos(a + d) * r, Math.sin(a + d) * r]; add('bloom', [[0, 0], q(0.72, -0.5), q(1, -0.17), q(1, 0.17), q(0.72, 0.5)], 0, [0, 1, 2, 0, 2, 3, 0, 3, 4]) }
  add('bloom', [[0, 0], ...[...Array(6).keys()].map(k => [Math.cos(k * Math.PI / 3) * 0.32, Math.sin(k * Math.PI / 3) * 0.32])], 1, [...Array(6).keys()].flatMap(k => [0, 1 + k, 1 + (k + 1) % 6]))
  add('bloom', [[-0.12, 0], [0.12, 0], [0, 1]], 2, [0, 1, 2])
  const view = new DataView(bin.buffer, P * P)
  let triangles = 0
  for (const patch of plan.patches) {
    const n = patch.count, root = new Float32Array(n * 3), paper = new Float32Array(n * 2), more = new Float32Array(n * 3), side = new Float32Array(n * 3)
    for (let i = 0; i < n; i++) {
      const o = (patch.first + i) * 16, w = k => view.getUint16(o + k * 2, true) / 65535
      root.set([(w(0) - 0.5) * 16, (w(1) - 0.5) * 16, (w(2) - 0.5) * 16], i * 3)
      paper.set([w(3), w(4)], i * 2)
      more.set([view.getUint8(o + 11) / 255, view.getUint8(o + 12) / 255 * 0.3, view.getUint8(o + 10)], i * 3)
      side.set([0, 1, 2].map(k => view.getInt8(o + 13 + k) / 127), i * 3)
    }
    const g = new THREE.InstancedBufferGeometry(), [pts, idx] = SHAPE[patch.kind]
    g.setAttribute('position', new THREE.Float32BufferAttribute(pts.flat(), 3))
    g.setIndex(idx)
    for (const [k, v, s] of [['root', root, 3], ['paper', paper, 2], ['more', more, 3], ['side', side, 3]]) g.setAttribute(k, new THREE.InstancedBufferAttribute(v, s))
    g.instanceCount = n
    triangles += n * idx.length / 3
    if (!world.awake.has(patch.paper)) continue
    const tex = world.papers[patch.paper].texture
    Object.assign(tex, { generateMipmaps: true, minFilter: THREE.LinearMipmapLinearFilter, needsUpdate: true })
    const m = new THREE.Mesh(g, new THREE.ShaderMaterial({ side: THREE.DoubleSide, toneMapped: false, uniforms: { ...shared, ...melts[patch.paper], ripple, map: { value: tex } },
      vertexShader: `${head}${MELT}attribute vec3 root, side; attribute vec2 paper; attribute vec3 more; varying vec3 tint;
vec3 paint(float mip) { return melt(textureLod(map, paper, mip).rgb, textureLod(was, paper, mip).rgb, paper); }
void main() { vec2 shape = position.xy; float part = position.z, seed = more.x, size = more.y, extra = more.z; ${BODY[patch.kind]} gl_Position = projectionMatrix * viewMatrix * vec4(at, 1.0); }`,
      fragmentShader: 'varying vec3 tint; void main() { gl_FragColor = vec4(tint, 1.0); }' }))
    m.frustumCulled = false
    world.scene.add(m)
  }
  // ---- 原来的模型：在 toon.js 的画法里插进同样的几步 ----
  const actors = new Set(Object.keys(world.actors)), done = Object.keys(world.entities).filter(id => world.awake.has(id) && id !== plan.sky).length, sum = Object.keys(world.entities).length
  const grain = id => (actors.has(id) ? plan.grain.actors : plan.grain[id.replace(/\d+$/, '')]) ?? plan.grain.usual ?? 0.6
  /** 纹路坐标：按位置对回模型的点，和 LushForm.swift 的 marks、find 一样。 */
  const wear = (o, id) => {
    const span = plan.skins?.[id], at = o.geometry.attributes.position, to = new Float32Array(at.count * 4), p = new THREE.Vector3()
    if (span) {
      const marks = new Map()
      for (let i = 0; i < span.count; i++) { const f = span.first + i * 20; marks.set([0, 2, 4].map(k => form.getUint16(f + k, true)).join(), [8, 12, 16].map(k => form.getFloat32(f + k, true)).concat(form.getUint8(f + 6))) }
      o.updateWorldMatrix(true, false)
      let found = 0
      for (let i = 0; i < at.count; i++) {
        const q = p.fromBufferAttribute(at, i).applyMatrix4(o.matrixWorld).toArray().map(v => Math.min(Math.max(Math.round((v / 16 + 0.5) * 65535), 0), 65535))
        let one = marks.get(q.join())
        for (let k = 0; k < 27 && !one; k++) one = marks.get([q[0] + k % 3 - 1, q[1] + Math.floor(k / 3) % 3 - 1, q[2] + Math.floor(k / 9) - 1].join())
        if (one) { to.set(one, i * 4); found++ }
      }
      if (o.userData.material !== 'ink' || plan.soft.some(n => id.startsWith(n))) hits[`${id} ${o.userData.material}`] = `${found}/${at.count}`
    }
    o.geometry = o.geometry.clone()
    o.geometry.setAttribute('skin', new THREE.BufferAttribute(to, 4))
  }
  /** lush-form.bin 里的一张网，已经换到 o 自己的坐标里。part：0 画面，1 描边。 */
  const netOf = (span, part, o) => {
    const g = new THREE.BufferGeometry(), P = new Float32Array(span.points * 3), N = new Float32Array(span.points * 3), uv = new Float32Array(span.points * 2)
    for (let i = 0; i < span.points; i++) {
      const f = span.first + i * 24
      for (let k = 0; k < 3; k++) { P[i * 3 + k] = form.getFloat32(f + k * 4, true); N[i * 3 + k] = form.getInt8(f + 12 + k) / 127 }
      uv.set([form.getFloat32(f + 16, true), part ? 0 : 1 - form.getFloat32(f + 20, true)], i * 2)
    }
    const from = span.first + span.points * 24 + (part ? span.corners * 4 : 0)
    g.setAttribute('position', new THREE.BufferAttribute(P, 3)); g.setAttribute('normal', new THREE.BufferAttribute(N, 3)); g.setAttribute('uv', new THREE.BufferAttribute(uv, 2))
    g.setIndex([...Array(part ? span.inkCorners : span.corners).keys()].map(i => form.getUint32(from + i * 4, true)))
    if (o) { o.updateWorldMatrix(true, false); g.applyMatrix4(o.matrixWorld.clone().invert()) }
    return g
  }
  const hits = {}, seaSunk = () => { const k = Math.min(Math.max((Math.min(1, state.alive.value / 0.6) * state.rich.value - 0.5) / 0.47, 0), 1); return k * k * (3 - 2 * k) }
  const SKIN = ['void main() {', 'attribute vec4 skin; varying vec4 vSkin; uniform float sunk;\nvoid main() {'], CARRY = ['vN = n;', 'vSkin = skin; if (skin.w > 6.5) w.xyz = mix(w.xyz, skin.xyz, sunk); vN = n;']
  const sunk = { value: 0 }, off = { value: 0 }
  state.settle = () => { // 和 LushMix.sink、LushMix.line 一样
    const smooth = t => { const k = Math.min(Math.max(t, 0), 1); return k * k * (3 - 2 * k) }
    const cover = state.alive.value * state.rich.value
    sunk.value = smooth((cover - 0.5) / 0.47)
    for (const u of lines) { const thin = 0.0014 + (0.0007 - 0.0014) * u.line.value; u.ink.value = u.loses ? thin + (-0.0005 - thin) * state.alive.value : thin; u.tint.value.set(0.11 + (0.36 - 0.11) * u.line.value, 0.11 + (0.25 - 0.11) * u.line.value, 0.118 + (0.23 - 0.118) * u.line.value) }
  }
  const lines = []
  const patch = (o, change, uniforms = {}) => {
    const m = o.material = o.material.clone()
    for (const k of ['field', 'volume', 'baked', 'sunMap', 'sunMatrix', 'map']) if (m.uniforms[k]) m.uniforms[k] = world.oldUniforms(o, k)
    Object.assign(m.uniforms, shared, { sunk }, uniforms)
    m.fragmentShader = change(m.fragmentShader)
    let e = o
    while (e && !e.userData.element) e = e.parent
    const mine = melts[e?.userData.element.id]
    if (mine) {
      Object.assign(m.uniforms, mine, { ripple })
      m.fragmentShader = `${MELT}${m.fragmentShader.replace('c *= texture2D(map, vUv2);', 'c *= texture2D(map, vUv2); if (told > 0.75) c.rgb = melt(c.rgb, texture2D(was, vUv2).rgb, vUv2);')}`
    }
    m.needsUpdate = true
  }
  const lib = head.replace(/uniform sampler2D volume, clouds, shore, map;/, 'uniform sampler2D clouds, shore;').replace(/vec2 stored\([\s\S]*?\n}\n/, '').replace(/vec2 lightAt.*\n/, '')
  // 每天的惊喜：和小动物一样的画法。gifts 是 'old' 就照以前的样子
  const things = gifts ? days(world, JSON.parse(await text(files.daily)), gifts === 'old') : []
  const keep = new Map()
  world.scene.traverse(o => { if (o.isMesh && o.material.uniforms) keep.set(o, o.material.uniforms) })
  world.oldUniforms = (o, k) => keep.get(o)[k]
  const visit = (id, f) => world.entities[id]?.traverse(o => { if (o.isMesh && o.userData.material && o.userData.material !== 'ink' && !o.userData.material.startsWith('shadow_')) f(o) })
  // 日月星一开始就是圆的，描边也跟着换
  for (const id of Object.keys(plan.nets ?? {})) world.entities[id]?.traverse(o => { if (o.isMesh && !o.userData.material?.startsWith('shadow_')) o.geometry = netOf(plan.nets[id], o.userData.material === 'ink' ? 1 : 0, o) })
  for (const id of Object.keys(world.entities)) {
    const isWater = plan.water.includes(id), isGround = plan.ground.includes(id.replace(/\d+$/, ''))
    if (id === plan.sky) {
      visit(id, o => patch(o, s => s.replace('void main() {', `${lib}\nvoid main() {`).replace(/gl_FragColor = c;\s*}\s*$/, `vec3 d = normalize(vP); vec4 her = ${skyInk ? 'vec4(1.0, 0.35, 0.25, 1.0) * vec4(vec3(1.0), smoothstep(0.1, -0.1, d.x))' : 'vec4(0.0)'}; c.rgb = lushSky(c.rgb, d, cloudIn(d), her, ${skyInk ? 'vec4(1.0, 0.35, 0.25, 0.5)' : 'vec4(0.0)'}, min(1.0, alive * ${(done / sum / 0.6).toFixed(3)}), tintIn(lushTintSpot(d))); gl_FragColor = c; }`)))
      continue
    }
    if (!world.awake.has(id)) continue
    const lit = isWater => s => s.replace('vec2 light = baked', `vec4 G0 = groundIn(vP); float on = lushOnGround(G0, vP.y, n.y), dim = 0.0, line = 0.0;
  for (int i = 0; i < ${FEET}; i++) { dim = max(dim, lushPush(vP, feet[i], talls[i]).w * rich); ${isWater ? 'line = max(line, lushRing(vP, feet[i], clock) * swims[i]);' : ''} }
  c.rgb *= mix(1.0, (1.0 - line * 0.5) * lushBank(G0.x, n.y), alive);
  on *= alive;
  vec2 light = baked`).replace('vec3 shade = mix(', `sun = mix(sun, smoothstep(-0.15, 0.75, dot(n, normalize(vec3(-0.62, 0.8, 0.42)))) * G0.z * (1.0 - dim * 0.85), on);
  vec3 shade = mix(`).replace(/if \(baked > 0\.5\) c\.rgb \*= (mix\(vec3\(0\.62.*\));/, 'c.rgb *= mix($1, lushHollow(G0.y), on);')
    const water = `vec3 V0 = normalize(cameraPosition - vP), N0 = lushRipple(vP.xz, clock), R0 = reflect(-V0, N0);
  float deep = clamp(groundIn(vP).x * 2.0 - 1.0, 0.0, 1.0);
  vec4 W0 = lushWater(c.rgb, vP, N0, V0, mix(lushBlue(R0, tintIn(lushTintSpot(R0))), lushHeaven(R0, cloudIn(R0), tintIn(lushTintSpot(R0))), rich), deep, clock, lushFall(normalize(vN).y) * alive); c.rgb = mix(c.rgb, W0.rgb, alive); float glint = W0.w * alive;`
    visit(id, o => { wear(o, id); patch(o, s => (isGround ? lit(isWater)(s) : s.replace(/vec2 light = baked[^;]*;/, `vec3 e1 = normalize(cross(n, abs(n.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0))), e2 = cross(e1, n);
  vec2 light = mix(stored(vP + n * 0.14), (stored(vP + n * 0.2 + e1 * 0.1) + stored(vP + n * 0.2 - e1 * 0.1) + stored(vP + n * 0.2 + e2 * 0.1) + stored(vP + n * 0.2 - e2 * 0.1)) * 0.25, 0.8 * alive * rich);${plan.nets?.[id] ? ' light = vec2(1.0);' : ''}`)).replace('void main() {', `varying vec4 vSkin;\n${lib}\nvoid main() {`)
      .replace('#ifdef SHADE\n  vec3 n', `c.rgb = lushGrain(c.rgb, vP, ${grain(id).toFixed(3)} * alive, rich); c.rgb = lushSkin(c.rgb, vSkin.xyz, floor(vSkin.w + 0.5), normalize(vN).y, alive * rich);\n  ${isWater ? water : ''}\n  #ifdef SHADE\n  vec3 n`)
      .replace('c.rgb *= shade;', isWater ? 'shade += glint; c.rgb *= shade;' : 'c.rgb *= shade;')); o.material.vertexShader = o.material.vertexShader.replace(...SKIN).replace(...CARRY) })
    const soft = plan.nets?.[`soft_${id}`]
    if (soft) { // 套在外面的软云，照 Lush.metal 的 lushSoftSurface
      const m = new THREE.Mesh(netOf(soft, 0), new THREE.ShaderMaterial({ transparent: true, depthWrite: false, toneMapped: false, uniforms: { ...shared, map: { value: world.papers[id].texture } },
        vertexShader: `${head}varying vec3 vAt, vN; varying vec2 vPaper; void main() { vAt = position; vN = normal; vPaper = uv; vec3 w = position + normalize(normal) * lushSoftPuff(position); gl_Position = projectionMatrix * viewMatrix * vec4(w, 1.0); }`,
        fragmentShader: `${head}varying vec3 vAt, vN; varying vec2 vPaper; void main() { vec3 v = normalize(cameraPosition - vAt); vec4 S = lushSoft(texture2D(map, vPaper).rgb, vAt, normalize(vN), v, clock); gl_FragColor = vec4(S.rgb, S.a * alive * rich); }` }))
      m.frustumCulled = false
      world.scene.add(m)
      state.soft = [...(state.soft ?? []), m]
    }
  }
  if (gifts !== 'old') for (const { skin, ink } of things) {
    patch(skin, s => s.replace(/vec2 light = baked[^;]*;/, `vec3 e1 = normalize(cross(n, abs(n.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0))), e2 = cross(e1, n);
  vec2 light = mix(stored(vP + n * 0.14), (stored(vP + n * 0.2 + e1 * 0.1) + stored(vP + n * 0.2 - e1 * 0.1) + stored(vP + n * 0.2 + e2 * 0.1) + stored(vP + n * 0.2 - e2 * 0.1)) * 0.25, 0.8 * alive * rich);`)
      .replace('void main() {', `${lib}\nvoid main() {`).replace('#ifdef SHADE\n  vec3 n', `c.rgb = lushGrain(c.rgb, vP, ${plan.grain.actors.toFixed(3)} * alive, rich);\n  #ifdef SHADE\n  vec3 n`))
    ink.material.vertexShader = ink.material.vertexShader.replace('(abs(uv.x) * s), 0.0, 1.0)', '(abs(uv.x) * s), -0.5, 1.0)')
    lines.push({ ink: ink.material.uniforms.ink, tint: ink.material.uniforms.tint, line: state.line, loses: false })
  }
  for (const id of swimmers) world.entities[id]?.traverse(o => { if (o.isMesh && o.userData.material?.startsWith('shadow_')) o.visible = false }) // 水波圈由水面自己画
  const sea = plan.sea && world.scene.getObjectByName(plan.sea)
  const seas = []
  sea?.traverse(o => { if (o.isMesh && o.material.uniforms && o.userData.material !== 'ink' && !o.userData.material?.startsWith('shadow_')) seas.push(o) })
  for (const solid of seas) {
    // 不透明的那份留着往里收，半透明的盖在外面
    const o = solid.clone()
    o.material = solid.material
    keep.set(o, keep.get(solid))
    solid.parent.add(o)
    wear(solid, plan.sea)
    patch(solid, s => s, { sunk: { get value() { return seaSunk() } } })
    solid.material.vertexShader = solid.material.vertexShader.replace(...SKIN).replace(...CARRY)
    const mine = skyInk ? 'vec4(1.0, 0.35, 0.25, 0.5)' : 'vec4(0.0)'
    patch(o, s => s.replace('void main() {', `varying float vDome;\n${lib}\nvoid main() {`).replace(/gl_FragColor = c;\s*}\s*$/, `vec3 V1 = normalize(cameraPosition - vP); vec3 T1 = lushSeaTone(tintIn(lushSeaSpot())); vec4 M1 = ${mine}, A1 = lushMist(vP, normalize(vN), V1, mix(lushBlue(-V1, tintIn(lushTintSpot(-V1))), M1.rgb, M1.a) / T1, clock, distance(cameraPosition, vP), vDome); A1.rgb *= T1; gl_FragColor = vec4(lushWarm(A1.rgb, M1.rgb, M1.a), A1.a * min(1.0, alive / 0.6)); }`))
    // App 的 scene.usdz 里顶点是 Z 朝上的，靠外层节点转正；这里的 glb 已经转正了。先还原成 App 拿到的样子，再照 Lush.swift 的 smooth 做
    const turn = new THREE.Matrix4().makeRotationX(-Math.PI / 2)
    o.geometry = o.geometry.clone().applyMatrix4(turn.clone().invert())
    if (localSea) o.applyMatrix4(turn)          // 重现第四轮的错：没转正就拿去算
    else o.geometry.applyMatrix4(turn)
    o.geometry = rounder(o.geometry)
    Object.assign(o.material, { transparent: true, depthWrite: false })
    o.material.vertexShader = o.material.vertexShader.replace('void main() {', `varying float vDome; uniform float alive;\n${math}\nvoid main() {`).replace('vN = n;', 'vDome = uv.x; mat3 turned = mat3(modelMatrix); vec3 own = normalize(normal); float puffed = lushPuff(w.xyz) * alive; vN = normalize(turned * lushPuffFacing(w.xyz, own)); w.xyz += turned * own * puffed;')
  }
  world.scene.traverse(o => {
    if (!o.isMesh || o.userData.material !== 'ink') return
    let e = o
    while (e && !e.userData.element) e = e.parent
    const id = e?.userData.element.id, isDraft = world.drafted?.has(id)
    if (!id || !world.awake.has(id) && !isDraft) return
    const isCloud = !!plan.nets?.[`soft_${id}`]
    o.material = o.material.clone()
    Object.assign(o.material.uniforms, { sunk: isCloud ? sunk : off })
    if (isCloud) { wear(o, id); o.material.vertexShader = o.material.vertexShader.replace(...SKIN).replace(...CARRY) }
    o.material.vertexShader = o.material.vertexShader.replace('(abs(uv.x) * s), 0.0, 1.0)', '(abs(uv.x) * s), -0.5, 1.0)')
    lines.push({ ink: o.material.uniforms.ink, tint: o.material.uniforms.tint, line: isDraft ? { value: 1 } : state.line, loses: !isDraft && (isCloud || !!plan.nets?.[id]) })
  })
  state.settle()
  /** 几点了：每种着色器最后一步都换成夜里、傍晚看到的颜色，用 App 的 HourMath.h 原文。月亮星星自己发光。 */
  const hour = (await text(files.hour)).replace(/^\s*#(ifndef|define|endif).*$/gm, '').replace(/\bstatic /g, '').replace(/float([234])\b/g, 'vec$1')
  const night = { value: 0 }, glow = { value: 0 }, dressed = new Set()
  world.scene.traverse(o => {
    if (!o.isMesh || !o.material.isShaderMaterial || o.userData.material?.startsWith('shadow_') || o.userData.material?.startsWith('door_glow')) return
    let e = o
    while (e && !e.userData.element) e = e.parent
    const own = /^(moon|star)/.test(e?.userData.element.id ?? '') && o.userData.material !== 'ink' ? 1 : 0
    if (own) { const u = o.material.uniforms; o.material = o.material.clone(); o.material.uniforms = { ...u } }
    const m = o.material
    if (dressed.has(m)) return
    dressed.add(m)
    const at = /varying vec3 vP\b|varying vec3 vN, vP|\bvP\b/.test(m.fragmentShader) ? 'vP' : /\bvAt\b/.test(m.fragmentShader) ? 'vAt' : 'vec3(0.0)'
    Object.assign(m.uniforms, { night, glow })
    m.fragmentShader = `${m.fragmentShader.replace(/void main\(\)/, 'void day()')}
uniform float night, glow;
${hour}
void main() { day(); gl_FragColor.rgb = hourSeen(clamp(gl_FragColor.rgb, 0.0, 1.0), ${at}, night, glow, ${own}.0); }`
    m.needsUpdate = true
  })
  Object.assign(state, { night, glow })
  /** 一样东西的正中间和对角线多长。 */
  const measure = id => { const b = new THREE.Box3().setFromObject(world.entities[id] ?? world.scene.getObjectByName(id)); return { mid: b.getCenter(new THREE.Vector3()).toArray(), long: b.getSize(new THREE.Vector3()).length() } }
  return { triangles, plan, state, hits, measure, melts, ripple }
}
