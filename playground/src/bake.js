// 把太阳的影子和缝隙里的暗提前算好，存成一张图给 App 用（App 的引擎不给自定义材质提供影子）。
// 岛的上空切成 120×56×120 个小格，每格记两样：晒不晒得到太阳（红）、看得到多少天（绿）。一层一层铺在一张图里。
// 只算不动的东西；动物走进树荫时，查它所在的格子就会变暗。由 tools/bake-light.mjs 调用。
import * as THREE from 'three'
import { RULES } from './rules.js'
import { casts, solid } from './light.js'
import { VOLUME as V } from './volume.js'

const W = V.res[0] * V.tiles[0], H = V.res[2] * V.tiles[1]
const SUNS = 24, SKIES = 96

const seen = new THREE.ShaderMaterial({
  vertexShader: 'void main() { gl_Position = vec4(position.xy, 0.0, 1.0); }',
  fragmentShader: /* glsl */`
uniform highp sampler2DShadow map;
uniform mat4 matrix;
void main() {
  vec2 at = floor(gl_FragCoord.xy), tile = floor(at / vec2(${V.res[0]}.0, ${V.res[2]}.0)), cell = at - tile * vec2(${V.res[0]}.0, ${V.res[2]}.0);
  vec3 p = vec3(cell.x, tile.x + tile.y * ${V.tiles[0]}.0, cell.y) + 0.5;
  p = vec3(${V.origin.map(v => v.toFixed(2)).join(', ')}) + p / vec3(${V.res.map(v => v.toFixed(1)).join(', ')}) * vec3(${V.size.map(v => v.toFixed(2)).join(', ')});
  vec3 q = (matrix * vec4(p, 1.0)).xyz;
  gl_FragColor = vec4(vec3(textureLod(map, vec3(q.xy, q.z - 0.0015), 0.0)), 1.0);
}`,
  uniforms: { map: { value: null }, matrix: { value: new THREE.Matrix4() } }, depthTest: false, depthWrite: false, toneMapped: false,
})

/** 返回 { width, height, data }，data 是 RGBA。 */
export function bake(world, renderer) {
  const R = RULES.light.reach + 1.5, eye = new THREE.OrthographicCamera(-R, R, R, -R, 0.5, R * 4)
  const depth = new THREE.WebGLRenderTarget(2048, 2048)
  depth.depthTexture = new THREE.DepthTexture(2048, 2048)
  depth.depthTexture.compareFunction = THREE.LessEqualCompare
  depth.depthTexture.minFilter = depth.depthTexture.magFilter = THREE.LinearFilter
  const atlas = new THREE.WebGLRenderTarget(W, H, { depthBuffer: false }), pixels = new Uint8Array(W * H * 4)
  const sheet = new THREE.Mesh(new THREE.PlaneGeometry(2, 2), seen), stage = new THREE.Scene(), flat = new THREE.OrthographicCamera(-1, 1, 1, -1, 0, 1)
  sheet.frustumCulled = false
  stage.add(sheet)
  const { scene } = world, off = [], back = scene.background
  scene.traverse(o => { if ((o.isMesh || o.isSprite || o.isLine) && o.visible && !(casts(o) && !moves(o))) off.push(o) })
  for (const o of off) o.visible = false
  scene.background = null

  const look = (dir, sum) => {
    eye.position.copy(dir).multiplyScalar(R * 2)
    eye.up.set(0, Math.abs(dir.y) > 0.99 ? 0 : 1, Math.abs(dir.y) > 0.99 ? 1 : 0)
    eye.lookAt(0, 0, 0)
    eye.updateMatrixWorld()
    scene.overrideMaterial = solid
    renderer.setRenderTarget(depth)
    renderer.clear()
    renderer.render(scene, eye)
    scene.overrideMaterial = null
    seen.uniforms.map.value = depth.depthTexture
    seen.uniforms.matrix.value.makeScale(0.5, 0.5, 0.5).setPosition(0.5, 0.5, 0.5).multiply(eye.projectionMatrix).multiply(eye.matrixWorldInverse)
    renderer.setRenderTarget(atlas)
    renderer.render(stage, flat)
    renderer.readRenderTargetPixels(atlas, 0, 0, W, H, pixels)
    for (let i = 0; i < sum.length; i++) sum[i] += pixels[i * 4]
  }
  const sun = new Float32Array(W * H), sky = new Float32Array(W * H), main = new THREE.Vector3(...RULES.light.sun).normalize()
  const side = new THREE.Vector3().crossVectors(main, new THREE.Vector3(0, 1, 0)).normalize(), up = new THREE.Vector3().crossVectors(side, main)
  // 太阳当成有一点大的一片，影子边缘才软
  for (let i = 0; i < SUNS; i++) { const r = Math.sqrt((i + 0.5) / SUNS) * 0.07, a = i * 2.39996; look(main.clone().addScaledVector(side, Math.cos(a) * r).addScaledVector(up, Math.sin(a) * r).normalize(), sun) }
  // 天空均匀看一圈
  for (let i = 0; i < SKIES; i++) { const y = (i + 0.5) / SKIES * 0.94 + 0.06, r = Math.sqrt(1 - y * y), a = i * 2.39996; look(new THREE.Vector3(Math.cos(a) * r, y, Math.sin(a) * r), sky) }
  for (const o of off) o.visible = true
  scene.background = back
  renderer.setRenderTarget(null)

  // 东西里面的格子永远是黑的，会把黑边渗到表面上：用旁边露在外面的格子填
  const [nx, ny, nz] = V.res, at = (x, y, z) => (z + Math.floor(y / V.tiles[0]) * nz) * W + x + (y % V.tiles[0]) * nx
  const good = new Uint8Array(W * H), s = new Float32Array(W * H), k = new Float32Array(W * H)
  for (let i = 0; i < s.length; i++) { s[i] = sun[i] / SUNS / 255; k[i] = sky[i] / SKIES / 255 }
  const step = V.size.map((v, i) => v / V.res[i])
  for (let y = 0; y < ny; y++) for (let z = 0; z < nz; z++) for (let x = 0; x < nx; x++) {
    good[at(x, y, z)] = world.field.distance(V.origin[0] + (x + 0.5) * step[0], V.origin[1] + (y + 0.5) * step[1], V.origin[2] + (z + 0.5) * step[2]) > 0.02 ? 1 : 0
  }
  for (let round = 0; round < 4; round++) {
    const add = []
    for (let y = 0; y < ny; y++) for (let z = 0; z < nz; z++) for (let x = 0; x < nx; x++) {
      const i = at(x, y, z)
      if (good[i]) continue
      let n = 0, a = 0, b = 0
      for (const [dx, dy, dz] of [[1, 0, 0], [-1, 0, 0], [0, 1, 0], [0, -1, 0], [0, 0, 1], [0, 0, -1]]) {
        const X = x + dx, Y = y + dy, Z = z + dz
        if (X < 0 || Y < 0 || Z < 0 || X >= nx || Y >= ny || Z >= nz) continue
        const j = at(X, Y, Z)
        if (good[j]) { n++; a += s[j]; b += k[j] }
      }
      if (n) add.push([i, a / n, b / n])
    }
    for (const [i, a, b] of add) { good[i] = 1; s[i] = a; k[i] = b }
  }
  const data = new Uint8Array(W * H * 4)
  for (let i = 0; i < s.length; i++) data.set([Math.round(s[i] * 255), Math.round(k[i] * 255), 0, 255], i * 4)
  return { width: W, height: H, data }
}

/** 会走的动物不算在里面。 */
function moves(o) {
  while (o && !o.userData.element) o = o.parent
  return !!o && o.userData.element.kind === 'actor'
}
