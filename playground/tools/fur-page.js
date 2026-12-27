// fur-look.mjs 的页面部分：把一只动物换成 usdz 倒出来的样子。毛、眼珠的画法和 App 的 Lush.metal（furIn、trimSeen）是同一套算式。
import * as THREE from 'three'

export async function wear(world, id, raw, lines) {
  const size = new DataView(raw).getUint32(0, true), head = JSON.parse(new TextDecoder().decode(new Uint8Array(raw, 4, size))), all = new Float32Array(raw, 4 + size)
  const actor = world.actors[id]
  let skin = null, ink = null
  actor.model.traverse(o => { if (o.isSkinnedMesh) { if (o.userData.material === 'ink') ink = o; else if (o.userData.material.startsWith('paint')) skin = o } })
  if (lines) { const p = world.papers[id]; p.lines = await createImageBitmap(lines); p.commit() }      // 身上只留鼻子和嘴的线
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
    const m = new THREE.Mesh(g, kind === 'ink' ? ink.material : kind === 'fur' ? furry(paint) : kind === 'eye' ? eyeball(paint) : paint)
    m.frustumCulled = false; m.userData = { material: kind === 'paint' ? skin.userData.material : kind, frame: p.frame }; holder.add(m)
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
function furry(paint) {
  const m = paint.clone()
  m.uniforms = { ...paint.uniforms }; m.side = THREE.DoubleSide
  m.vertexShader = m.vertexShader.replace('void main() {', 'varying vec2 vTip;\nvoid main() {').replace('vUv2 = uv;', 'vTip = floor(uv) * vec2(0.25, 1.0); vUv2 = fract(uv); vUv2.y = 1.0 - vUv2.y;')
  m.fragmentShader = `varying vec2 vTip;\n${m.fragmentShader.replace(/(#ifdef SHADE\s*\n\s*vec3 n = )/, `c.rgb *= mix(0.80, 1.05, vTip.x) * (0.95 + 0.1 * vTip.y / 7.0); c.rgb = mix(c.rgb, vec3(1.0), 0.05 * vTip.x);
  if (vTip.y > 7.5) c.rgb = vTip.y > 8.5 ? vec3(0.16, 0.12, 0.13) : vec3(1.0, 0.98, 0.95);\n$1`)}`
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
  vec3 own = texture2D(map, vPaper).rgb; float hue = max(own.r, max(own.g, own.b)) - min(own.r, min(own.g, own.b)), other = 0.0;
  for (int i = 0; i < 6; i++) { float t = float(i) * 1.0472; other += step(0.12, distance(own, texture2D(map, mid + vec2(cos(t), sin(t)) * vBall.zw * 1.35).rgb)); }
  c = mix(c, own * mix(0.45, 1.0, open), 0.9 * smoothstep(0.12, 0.3, hue) * step(3.5, other));
  c += vec3(0.55, 0.75, 1.0) * smoothstep(0.1, 0.95, r.y) * 0.16 + vec3(0.5) * pow(1.0 - max(dot(n, v), 0.0), 4.0) * 0.35;
  c = mix(c, vec3(1.0), smoothstep(0.27, 0.2, length((b - vec2(0.3, 0.42)) / vec2(1.0, 1.1))));
  c = mix(c, vec3(1.0), 0.75 * smoothstep(0.13, 0.08, length(b - vec2(-0.34, -0.42))));
  gl_FragColor = vec4(c * mix(vec3(1.0), vec3(0.62, 0.66, 0.85), night), 1.0);
}` })
}
