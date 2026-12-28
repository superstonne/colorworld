// fur-look.mjs 的页面部分：把一只动物换成 usdz 倒出来的样子。毛、眼珠的画法和 App 的 Lush.metal（furIn、trimSeen）是同一套算式。
import * as THREE from 'three'

export async function wear(world, id, raw, lines, { worn = 0, clothes = [], paper } = {}) {
  const size = new DataView(raw).getUint32(0, true), head = JSON.parse(new TextDecoder().decode(new Uint8Array(raw, 4, size))), all = new Float32Array(raw, 4 + size)
  const actor = world.actors[id]
  let skin = null, ink = null
  actor.model.traverse(o => { if (o.isSkinnedMesh) { if (o.userData.material === 'ink') ink = o; else if (o.userData.material.startsWith('paint')) skin = o } })
  if (lines) { const p = world.papers[id]; p.lines = await createImageBitmap(lines); p.commit() }      // 身上只留鼻子和嘴的线
  if (paper) { const p = world.papers[id]; p.clear(); p.brushLayer().getContext('2d').drawImage(await createImageBitmap(paper), 0, 0, 1600, 1200); p.commit() }      // 这个世界里没有的动物：整张画直接盖上
  const paint = skin.material, holder = new THREE.Group(), box = new THREE.Box3()
  actor.model.traverse(o => { if (o.isSkinnedMesh) o.visible = false })
  let from = 0
  for (const p of head.parts) {
    const data = all.subarray(from, from += p.corners * 8), g = new THREE.BufferGeometry(), b = new THREE.InterleavedBuffer(data, 8)
    g.setAttribute('position', new THREE.InterleavedBufferAttribute(b, 3, 0)); g.setAttribute('normal', new THREE.InterleavedBufferAttribute(b, 3, 3))
    const uv = new Float32Array(p.corners * 2)
    for (let i = 0; i < p.corners; i++) { uv[i * 2] = data[i * 8 + 6]; uv[i * 2 + 1] = data[i * 8 + 7] }
    g.setAttribute('uv', new THREE.BufferAttribute(uv, 2)); g.setAttribute('skin', new THREE.BufferAttribute(new Float32Array(p.corners * 4), 4))
    const kind = p.name.startsWith('fur') ? 'fur' : p.name.startsWith('eye') ? 'eye' : p.name.startsWith('ink') ? 'ink' : 'paint'
    // glb 的贴图坐标从上往下数，usdz 从下往上
    if (kind === 'paint') for (let i = 1; i < uv.length; i += 2) uv[i] = 1 - uv[i]
    const m = new THREE.Mesh(g, kind === 'ink' ? ink.material : kind === 'fur' ? furry(paint, false, worn) : kind === 'eye' ? eyeball(paint) : lines ? furry(paint, true) : paint)
    m.frustumCulled = false; m.userData = { material: kind === 'paint' ? skin.userData.material : kind, frame: p.frame }; holder.add(m)
  }
  // 穿着的衣服：只看有没有毛戳出来，涂成一个颜色
  for (const [i, raw] of clothes.entries()) {
    const size = new DataView(raw).getUint32(0, true), head = JSON.parse(new TextDecoder().decode(new Uint8Array(raw, 4, size))), all = new Float32Array(raw, 4 + size)
    let from = 0
    for (const p of head.parts) {
      const b = new THREE.InterleavedBuffer(all.subarray(from, from += p.corners * 8), 8), g = new THREE.BufferGeometry()
      if (p.name.startsWith('ink')) continue
      g.setAttribute('position', new THREE.InterleavedBufferAttribute(b, 3, 0)); g.setAttribute('normal', new THREE.InterleavedBufferAttribute(b, 3, 3))
      const m = new THREE.Mesh(g, new THREE.MeshNormalMaterial()); m.material.onBeforeCompile = s => { s.fragmentShader = s.fragmentShader.replace(/gl_FragColor = [^;]*;/, `gl_FragColor = vec4(vec3(${['0.25,0.45,0.95', '0.95,0.45,0.2', '0.2,0.7,0.5'][i % 3]}) * (0.6 + 0.4 * normalize(vNormal).y), 1.0);`) }
      m.material.side = THREE.DoubleSide; m.frustumCulled = false; m.userData = { material: 'cloth', frame: p.frame }; holder.add(m)
    }
  }
  actor.model.add(holder)
  actor.model.updateWorldMatrix(true, true)
  const front = new THREE.Vector3(1, 0, 0).transformDirection(holder.matrixWorld)
  const show = frame => { for (const m of holder.children) m.visible = m.userData.frame === frame; box.makeEmpty(); for (const m of holder.children) if (m.visible) { m.geometry.computeBoundingBox(); box.union(m.geometry.boundingBox.clone().applyMatrix4(holder.matrixWorld)) } }
  show(head.parts[0].frame)
  const s = box.getSize(new THREE.Vector3())
  return { show, front: Math.atan2(front.x, front.z), get box() { return { mid: box.getCenter(new THREE.Vector3()).toArray(), long: Math.max(s.x, s.y, s.z) } } }
}

// 贴图坐标的整数部分带着画法要的数，见 ios/tools/fur.py 开头
// uv 的 x：左右 + 2 × 第几排 + 8 × 耳朵；y：随机数 + 32 胡须 + 64 闭眼的线
const FUR = `varying vec4 vTip;
float furHash(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }
/** 一片毛上的这一点：x 是露不露出来，y 是这根毛的深浅（-0.5 到 0.5）。 */
vec2 furStrand(vec2 tip, float seed) {
  float x = tip.x * 14.0, id = floor(clamp(x, 0.0, 13.99)), f = x - id - 0.5, wide = fwidth(x), fine = 1.0 - smoothstep(0.45, 1.3, wide);
  float a = furHash(vec2(id, seed)), b = furHash(vec2(seed, id + 9.0)), edge = tip.x * 2.0 - 1.0, bow = edge * edge;
  // 每根从哪里露出来、到哪里为止都不一样，两边的短：看不出一片一片的方块
  float from = 0.30 * b + 0.22 * bow, to = (0.60 + 0.40 * a) * (1.0 - 0.35 * bow), t = clamp((tip.y - from) / (to - from), -1.0, 2.0);
  float half_ = 0.62 * min(1.0, 0.25 + t * 5.0) * (1.0 - t * t * t) + wide * 0.10;
  return vec2(step(abs(f), half_) * step(0.0, t) * step(t, 1.0), ((b - 0.5) * 0.9 + (0.10 - f * f) * 0.8) * fine);
}
/** 毛的颜色：根部深一点、更浓一点，梢上亮；颜色还是她涂的。皮肤按毛根算，露出来的地方不会成一个个斑点。 */
vec3 furTone(vec3 c, vec2 tip, float strand, float seed) {
  float deep = smoothstep(0.85, 0.1, tip.y);
  c *= mix(vec3(1.0), mix(vec3(0.86, 0.84, 0.87), c, 0.3), deep * 0.5);
  return c * (1.0 + 0.13 * strand + 0.05 * (seed / 31.0 - 0.5)) * mix(0.98, 1.04, tip.y);
}
/** 嘴里：上面被上嘴唇挡着，最深；越往下越透出肉色。舌头是圆的，前面亮。deep 是离嘴边多远，high 是在嘴里多高。 */
vec3 furMouth(vec3 c, float deep, float high, vec3 n, vec3 v, vec3 l) {
  float ink = smoothstep(0.55, 0.3, dot(c, vec3(0.299, 0.587, 0.114))) * smoothstep(0.0, 0.05, deep), red = smoothstep(0.25, 0.42, c.r - max(c.g, c.b)) * smoothstep(0.1, 0.4, deep);
  vec3 hollow = mix(vec3(0.50, 0.15, 0.17), vec3(0.09, 0.03, 0.055), smoothstep(0.08, 0.62, high)) * mix(0.55, 1.0, smoothstep(0.0, 0.35, deep));
  vec3 tongue = vec3(0.95, 0.45, 0.46) * mix(0.72, 1.08, clamp(dot(n, normalize(v + vec3(0.0, 0.7, 0.0))), 0.0, 1.0)) * mix(1.05, 0.62, smoothstep(0.25, 0.62, high));
  tongue += vec3(0.35) * pow(max(dot(n, normalize(l + v * 1.6)), 0.0), 40.0);
  return mix(mix(c, hollow, ink), tongue, red);
}
/** 鼻头：湿的，朝着光有一小块亮，上面映一点天。 */
vec3 furNose(vec3 c, vec3 n, vec3 v, vec3 l) {
  float ink = smoothstep(0.55, 0.25, dot(c, vec3(0.299, 0.587, 0.114)));
  vec3 r = reflect(-v, n);
  return c + ink * (vec3(0.10, 0.11, 0.14) * smoothstep(0.1, 0.9, r.y) + vec3(0.62) * pow(max(dot(n, normalize(l + v * 1.6 + vec3(0.0, 0.5, 0.0))), 0.0), 60.0) + vec3(0.06, 0.03, 0.03));
}
/** 毛边透光：背着眼睛的边上一圈，朝着太阳的那边更亮更暖。thin 是耳朵，薄，光能透过来。 */
vec3 furGlow(vec3 lit, vec3 c, vec3 n, vec3 v, vec3 l, float thin, float along) {
  float rim = pow(1.0 - clamp(dot(n, v), 0.0, 1.0), 2.6), sun = clamp(dot(n, l) * 0.6 + 0.45, 0.0, 1.0);
  lit += (c * 0.8 + 0.2) * vec3(1.0, 0.93, 0.80) * rim * (0.14 + 0.44 * sun) * (0.6 + 0.4 * along);
  float through = thin * clamp(dot(-v, l) * 0.5 + 0.5, 0.0, 1.0) * (1.0 - 0.6 * sun);
  return lit + c * vec3(0.22, 0.07, 0.04) * through;
}
`
// skin 是皮肤自己：没有一根根的毛，颜色和毛根一样
function furry(paint, skin = false, worn = 0) {
  const m = paint.clone()
  m.uniforms = { ...paint.uniforms }; m.side = skin ? THREE.FrontSide : THREE.DoubleSide
  m.vertexShader = skin ? m.vertexShader.replace('void main() {', 'varying vec4 vTip;\nvoid main() { vTip = vec4(0.5, 0.35, 16.0, 0.0);') : m.vertexShader.replace('void main() {', 'varying vec4 vTip; varying float vHide;\nvoid main() {').replace('vUv2 = uv;', `vec2 whole = floor(uv); float hide = floor(whole.x / 16.0), rest = whole.x - hide * 16.0, ear = step(8.0, rest), row = rest - ear * 8.0; vHide = (int(hide) & ${worn}) != 0 && whole.y < 127.5 ? 1.0 : 0.0;
  vTip = vec4(mod(row, 2.0), floor(row * 0.5) * 0.5, whole.y, ear); if (whole.y > 127.5) vTip = vec4(whole.x / 15.0, (whole.y - 128.0) / 31.0, 128.0, 0.0); vUv2 = fract(uv); vUv2.y = 1.0 - vUv2.y;`)
  // 夜色那一层把原来的主函数改名叫 day，外面再套一层
  const main = m.fragmentShader.includes('void day() {') ? 'void day() {' : 'void main() {'
  m.fragmentShader = (skin ? '' : 'varying float vHide;\n') + FUR + m.fragmentShader.replace(main, `${main}
  vec2 strand = ${skin ? 'vec2(1.0, -0.1)' : 'vTip.z < 31.5 ? furStrand(vTip.xy, floor(vTip.z + 0.5)) : vec2(1.0, 0.0)'}; if (strand.x < 0.5${skin ? '' : ' || vHide > 0.5'}) discard;`)
    .replace(/(#ifdef SHADE\s*\n\s*vec3 n = )/, `if (vTip.z < 31.5) c.rgb = furTone(c.rgb, vTip.xy, strand.y, vTip.z); else if (vTip.z > 127.5) c.rgb = furMouth(c.rgb, vTip.x, vTip.y, normalize(vN), normalize(cameraPosition - vP), normalize(vec3(-0.62, 0.8, 0.42))); else if (vTip.z < 95.5) c.rgb = vTip.z > 63.5 ? vec3(0.16, 0.12, 0.13) : vec3(1.0, 0.98, 0.95);
  vec3 furOwn = c.rgb;\n$1`)
  const before = m.fragmentShader
  const anchor = /(c\.rgb \*= [^\n]*light\.y\)\);)/
  m.fragmentShader = before.replace(anchor, '$1\n  if (vTip.z < 31.5) c.rgb = furGlow(c.rgb, furOwn, n, v, normalize(vec3(-0.62, 0.8, 0.42)), vTip.w, vTip.y);\n  if (vTip.z > 95.5 && vTip.z < 127.5) c.rgb = furNose(c.rgb, n, v, normalize(vec3(-0.62, 0.8, 0.42)));')
  if (m.fragmentShader === before) throw new Error('毛边透光没接上')
  m.needsUpdate = true
  return m
}

/** 眼珠：虹膜、瞳孔、亮点都是算的，亮点永远朝着光，不跟着头转。 */
function eyeball(paint) {
  return new THREE.ShaderMaterial({ toneMapped: false, side: THREE.DoubleSide, uniforms: { map: paint.uniforms.map, night: paint.uniforms.night ?? { value: 0 } },
    vertexShader: `varying vec4 vBall; varying vec3 vN, vP; varying vec2 vPaper;
void main() { vec2 whole = floor(uv), half2 = floor(whole / 64.0); vBall = vec4((whole - half2 * 64.0 - 31.0) / 31.0, half2 / 512.0); vPaper = fract(uv); vPaper.y = 1.0 - vPaper.y;
  vec4 w = modelMatrix * vec4(position, 1.0); vN = normalize(mat3(modelMatrix) * normal); vP = w.xyz; gl_Position = projectionMatrix * viewMatrix * w; }`,
    fragmentShader: `varying vec4 vBall; varying vec3 vN, vP; varying vec2 vPaper; uniform sampler2D map; uniform float night;
void main() {
  vec3 iris = vec3(0.30, 0.17, 0.09), n = normalize(vN), v = normalize(cameraPosition - vP), r = reflect(-v, n);
  vec2 b = vBall.xy, mid = vPaper - vec2(b.x, -b.y) * vBall.zw;
  float d = length(b), a = atan(b.y, b.x), open = smoothstep(0.47, 0.58, d);
  vec3 c = iris * mix(0.5, 1.7, smoothstep(0.7, -0.8, b.y)) * (0.9 + 0.1 * sin(a * 34.0) * smoothstep(0.3, 0.7, d));
  c = mix(c, iris * 0.18, smoothstep(0.74, 0.97, d));
  c = mix(vec3(0.035, 0.028, 0.035), c, open);
  vec3 own = texture2D(map, vPaper).rgb; float hue = max(own.r, max(own.g, own.b)) - min(own.r, min(own.g, own.b)), same = 0.0, wide = 0.0;
  // 只有眼睛上有、旁边两圈都没有的颜色才算她特意画的；后 4 个点去掉笔迹边上混出来的细线
  for (int i = 0; i < 36; i++) {
    float t = float(i) * 0.3927;
    vec2 spot = i < 32 ? mid + vec2(cos(t), sin(t)) * vBall.zw * (i < 16 ? 1.6 : 2.6) : vPaper + vec2(cos(t * 4.0), sin(t * 4.0)) * vec2(0.003, 0.004);
    float like = 1.0 - step(0.12, distance(own, textureLod(map, spot, 0.0).rgb));
    if (i < 32) { same += like; } else { wide += like; }
  }
  c = mix(c, own * mix(0.45, 1.0, open), 0.9 * smoothstep(0.12, 0.3, hue) * (1.0 - step(0.5, same)) * step(2.5, wide));
  // 上半边映着天，下半边透着光，最外面一圈深，下眼睑上有一线水光
  float sky = smoothstep(-0.02, 0.22, b.y - 0.10 + 0.22 * b.x * b.x) * smoothstep(1.0, 0.72, d);
  c = mix(c, vec3(0.42, 0.62, 0.90) * (0.45 + 0.55 * b.y), 0.62 * sky);
  c += iris * vec3(1.9, 1.5, 1.1) * smoothstep(0.42, 0.0, length((b - vec2(-0.05, -0.58)) / vec2(1.3, 0.62))) * 0.8;
  c *= mix(1.0, 0.25, smoothstep(0.84, 0.99, d));
  c += vec3(0.85, 0.9, 1.0) * smoothstep(0.05, 0.0, abs(d - 0.90)) * smoothstep(-0.55, -0.95, b.y / max(d, 0.01)) * 0.35;
  c = mix(c, vec3(1.0), smoothstep(0.23, 0.17, length((b - vec2(0.27, 0.40)) / vec2(1.0, 1.15))));
  c = mix(c, vec3(1.0), 0.6 * smoothstep(0.12, 0.05, length(b - vec2(-0.34, -0.42))));
  gl_FragColor = vec4(c * mix(vec3(1.0), vec3(0.62, 0.66, 0.85), night), 1.0);
}` })
}
