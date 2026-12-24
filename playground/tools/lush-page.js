// 在浏览器里用 App 的画法（ios/ColorWorld/World/LushMath.h 原文）和 App 的数据（lush.json、lush.bin）画森林新画面。
// 由 tools/lush-preview.mjs 打开；着色器外面那一层照 Lush.metal 抄，改了那边这里要跟着改。
import * as THREE from 'three'
import { volume, field } from '/src/toon.js'
import { VOLUME as V } from '/src/volume.js'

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
export async function lush(world, files, clock = 4, skyInk = false, localSea = false) {
  const math = (await text(files.math)).replace(/^\s*#(ifndef|define|endif).*$/gm, '').replace(/\bstatic /g, '')
    .replace(/float([234])\b/g, 'vec$1').replace(/\batan2\(/g, 'atan(')
  const plan = JSON.parse(await text(files.plan)), bin = new Uint8Array(await fetch(files.bin).then(r => r.arrayBuffer()))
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

  const feet = [], talls = [], swims = []
  for (const id of Object.keys(world.actors).sort().slice(0, FEET)) {
    const a = world.actors[id], s = new THREE.Box3().setFromObject(a.entity).getSize(new THREE.Vector3())
    feet.push(new THREE.Vector4(...a.entity.position.toArray(), Math.max(Math.max(s.x, s.z) / 2, 0.06)))
    talls.push(s.y)
    swims.push(/^(duck|fish)/.test(id) ? 1 : 0)
  }
  while (feet.length < FEET) { feet.push(new THREE.Vector4(0, -99, 0, 0.06)); talls.push(0); swims.push(0) }
  const shared = { volume, field, clouds: { value: clouds }, shore: { value: shore }, ground: { value: ground }, swims: { value: swims }, feet: { value: feet }, talls: { value: talls }, clock: { value: clock } }
  const head = `precision highp float;
uniform sampler2D volume, clouds, shore, map; uniform sampler2D ground; uniform vec4 feet[${FEET}]; uniform float talls[${FEET}], swims[${FEET}]; uniform float clock;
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
`
  // ---- 草、花、叶 ----
  const BODY = {
    grass: `vec3 w = lushWind(root, clock, 1.0), push = vec3(0.0); float shade = 0.0;
      for (int i = 0; i < ${FEET}; i++) { vec4 o = lushPush(root, feet[i], talls[i]); push += o.xyz; shade = max(shade, o.w); }
      vec3 at = lushBlade(root, size, seed, part, shape, lushGrassUp(root, seed, 1.0), w, push, lushBladeWidth(root, cameraPosition));
      vec4 g = groundIn(root); vec2 l = vec2(g.z, min(g.y / 0.86, 1.0));
      tint = lushBladeColor(paint(2.0), root, lushBladeShade(seed, part), shape.y, l.x * (1.0 - shade * 0.85), l.y, w.y);`,
    bloom: `float up = 1.0, shade = 0.0;
      for (int i = 0; i < ${FEET}; i++) { up *= lushMakeWay(root, feet[i], cameraPosition); shade = max(shade, lushPush(root, feet[i], talls[i]).w); }
      vec3 at = lushBloom(root, size, seed, part, shape, up, lushWind(root, clock, 1.0));
      vec2 l = vec2(groundIn(root).z, 1.0);
      tint = lushBloomColor(paint(1.0), part, shape, l.x * (1.0 - shade * 0.85));`,
    leaf: `vec3 n = normalize(side); vec3 at = lushLeaf(root, n, size, seed, shape, 1.0, lushWind(root, clock, 1.0), clock);
      vec2 l = lightAt(root + n * 0.14); tint = lushLeafColor(paint(1.0), n, seed, shape.y, l.x, l.y);`,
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
    const n = patch.count, root = new Float32Array(n * 3), paper = new Float32Array(n * 2), more = new Float32Array(n * 2), side = new Float32Array(n * 3)
    for (let i = 0; i < n; i++) {
      const o = (patch.first + i) * 16, w = k => view.getUint16(o + k * 2, true) / 65535
      root.set([(w(0) - 0.5) * 16, (w(1) - 0.5) * 16, (w(2) - 0.5) * 16], i * 3)
      paper.set([w(3), w(4)], i * 2)
      more.set([view.getUint8(o + 11) / 255, view.getUint8(o + 12) / 255 * 0.3], i * 2)
      side.set([0, 1, 2].map(k => view.getInt8(o + 13 + k) / 127), i * 3)
    }
    const g = new THREE.InstancedBufferGeometry(), [pts, idx] = SHAPE[patch.kind]
    g.setAttribute('position', new THREE.Float32BufferAttribute(pts.flat(), 3))
    g.setIndex(idx)
    for (const [k, v, s] of [['root', root, 3], ['paper', paper, 2], ['more', more, 2], ['side', side, 3]]) g.setAttribute(k, new THREE.InstancedBufferAttribute(v, s))
    g.instanceCount = n
    triangles += n * idx.length / 3
    const tex = world.papers[patch.paper].texture
    Object.assign(tex, { generateMipmaps: true, minFilter: THREE.LinearMipmapLinearFilter, needsUpdate: true })
    const m = new THREE.Mesh(g, new THREE.ShaderMaterial({ side: THREE.DoubleSide, toneMapped: false, uniforms: { ...shared, map: { value: tex } },
      vertexShader: `${head}attribute vec3 root, side; attribute vec2 paper, more; varying vec3 tint;
vec3 paint(float mip) { return textureLod(map, paper, mip).rgb; }
void main() { vec2 shape = position.xy; float part = position.z, seed = more.x, size = more.y; ${BODY[patch.kind]} gl_Position = projectionMatrix * viewMatrix * vec4(at, 1.0); }`,
      fragmentShader: 'varying vec3 tint; void main() { gl_FragColor = vec4(tint, 1.0); }' }))
    m.frustumCulled = false
    world.scene.add(m)
  }
  // ---- 原来的模型：在 toon.js 的画法里插进同样的几步 ----
  const actors = new Set(Object.keys(world.actors)), done = Object.keys(world.entities).filter(id => world.awake.has(id) && id !== plan.sky).length, sum = Object.keys(world.entities).length
  const grain = id => (actors.has(id) ? plan.grain.actors : plan.grain[id.replace(/\d+$/, '')]) ?? plan.grain.usual ?? 0.6
  const patch = (o, change, uniforms = {}) => {
    const m = o.material = o.material.clone()
    for (const k of ['field', 'volume', 'baked', 'sunMap', 'sunMatrix', 'map']) if (m.uniforms[k]) m.uniforms[k] = world.oldUniforms(o, k)
    Object.assign(m.uniforms, shared, uniforms)
    m.fragmentShader = change(m.fragmentShader)
    m.needsUpdate = true
  }
  const lib = head.replace(/uniform sampler2D volume, clouds, shore, map;/, 'uniform sampler2D clouds, shore;').replace(/vec2 stored\([\s\S]*?\n}\n/, '').replace(/vec2 lightAt.*\n/, '')
  const keep = new Map()
  world.scene.traverse(o => { if (o.isMesh && o.material.uniforms) keep.set(o, o.material.uniforms) })
  world.oldUniforms = (o, k) => keep.get(o)[k]
  const visit = (id, f) => world.entities[id]?.traverse(o => { if (o.isMesh && o.userData.material && o.userData.material !== 'ink' && !o.userData.material.startsWith('shadow_')) f(o) })
  for (const id of Object.keys(world.entities)) {
    const isWater = plan.water.includes(id), isGround = plan.ground.includes(id.replace(/\d+$/, ''))
    if (id === plan.sky) {
      visit(id, o => patch(o, s => s.replace('void main() {', `${lib}\nvoid main() {`).replace(/gl_FragColor = c;\s*}\s*$/, `vec3 d = normalize(vP); vec4 her = ${skyInk ? 'vec4(1.0, 0.35, 0.25, 1.0) * vec4(vec3(1.0), smoothstep(0.1, -0.1, d.x))' : 'vec4(0.0)'}; c.rgb = lushSky(c.rgb, d, cloudIn(d), her, ${skyInk ? 'vec4(1.0, 0.35, 0.25, 0.5)' : 'vec4(0.0)'}, ${Math.min(1, done / sum / 0.6).toFixed(3)}); gl_FragColor = c; }`)))
      continue
    }
    if (!world.awake.has(id)) continue
    const lit = isWater => s => s.replace('vec2 light = baked', `vec4 G0 = groundIn(vP); float on = lushOnGround(G0, vP.y, n.y), dim = 0.0, line = 0.0;
  for (int i = 0; i < ${FEET}; i++) { dim = max(dim, lushPush(vP, feet[i], talls[i]).w); ${isWater ? 'line = max(line, lushRing(vP, feet[i], clock) * swims[i]);' : ''} }
  c.rgb *= (1.0 - line * 0.5) * lushBank(G0.x, n.y);
  vec2 light = baked`).replace('vec3 shade = mix(', `sun = mix(sun, smoothstep(-0.15, 0.75, dot(n, normalize(vec3(-0.62, 0.8, 0.42)))) * G0.z * (1.0 - dim * 0.85), on);
  vec3 shade = mix(`).replace(/if \(baked > 0\.5\) c\.rgb \*= (mix\(vec3\(0\.62.*\));/, 'c.rgb *= mix($1, lushHollow(G0.y), on);')
    const water = `vec3 V0 = normalize(cameraPosition - vP), N0 = lushRipple(vP.xz, clock), R0 = reflect(-V0, N0);
  float deep = clamp(groundIn(vP).x * 2.0 - 1.0, 0.0, 1.0);
  vec4 W0 = lushWater(c.rgb, vP, N0, V0, lushHeaven(R0, cloudIn(R0)), deep, clock); c.rgb = W0.rgb; float glint = W0.w;`
    visit(id, o => patch(o, s => (isGround ? lit(isWater)(s) : s.replace(/vec2 light = baked[^;]*;/, `vec3 e1 = normalize(cross(n, abs(n.y) < 0.9 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0))), e2 = cross(e1, n);
  vec2 light = mix(stored(vP + n * 0.14), (stored(vP + n * 0.2 + e1 * 0.1) + stored(vP + n * 0.2 - e1 * 0.1) + stored(vP + n * 0.2 + e2 * 0.1) + stored(vP + n * 0.2 - e2 * 0.1)) * 0.25, 0.8);`)).replace('void main() {', `${lib}\nvoid main() {`)
      .replace('#ifdef SHADE\n  vec3 n', `c.rgb = lushGrain(c.rgb, vP, ${grain(id).toFixed(3)}, 1.0);\n  ${isWater ? water : ''}\n  #ifdef SHADE\n  vec3 n`)
      .replace('c.rgb *= shade;', isWater ? 'shade += glint; c.rgb *= shade;' : 'c.rgb *= shade;')))
  }
  for (const id of ['duck', 'fish']) world.entities[id]?.traverse(o => { if (o.isMesh && o.userData.material?.startsWith('shadow_')) o.visible = false }) // 水波圈由水面自己画
  const sea = plan.sea && world.scene.getObjectByName(plan.sea)
  sea?.traverse(o => {
    if (!o.isMesh || !o.material.uniforms || o.userData.material === 'ink' || o.userData.material?.startsWith('shadow_')) return
    const mine = skyInk ? 'vec4(1.0, 0.35, 0.25, 0.5)' : 'vec4(0.0)'
    patch(o, s => s.replace('void main() {', `varying float vDome;\n${lib}\nvoid main() {`).replace(/gl_FragColor = c;\s*}\s*$/, `vec3 V1 = normalize(cameraPosition - vP); vec4 M1 = ${mine}, A1 = lushMist(vP, normalize(vN), V1, mix(lushBlue(-V1), M1.rgb, M1.a), clock, distance(cameraPosition, vP), vDome); gl_FragColor = vec4(lushWarm(A1.rgb, M1.rgb, M1.a), A1.a); }`))
    // App 的 scene.usdz 里顶点是 Z 朝上的，靠外层节点转正；这里的 glb 已经转正了。先还原成 App 拿到的样子，再照 Lush.swift 的 smooth 做
    const turn = new THREE.Matrix4().makeRotationX(-Math.PI / 2)
    o.geometry = o.geometry.clone().applyMatrix4(turn.clone().invert())
    if (localSea) o.applyMatrix4(turn)          // 重现第四轮的错：没转正就拿去算
    else o.geometry.applyMatrix4(turn)
    o.geometry = rounder(o.geometry)
    Object.assign(o.material, { transparent: true, depthWrite: false })
    o.material.vertexShader = o.material.vertexShader.replace('void main() {', `varying float vDome;\n${math}\nvoid main() {`).replace('vN = n;', 'vDome = uv.x; mat3 turned = mat3(modelMatrix); vec3 own = normalize(normal); float puffed = lushPuff(w.xyz); vN = normalize(turned * lushPuffFacing(w.xyz, own)); w.xyz += turned * own * puffed;')
  })
  world.scene.traverse(o => { if (o.isMesh && o.userData.material === 'ink') { let e = o; while (e && !e.userData.element) e = e.parent; if (e && world.awake.has(e.userData.element.id)) { o.material = o.material.clone(); o.material.uniforms.ink.value = 0.0007 } } })
  return { triangles, plan }
}
