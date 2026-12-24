// 卡通着色和黑线描边。公式移植自 ios/ColorWorld/World/Toon.metal（和 Blender 预览 toon.py 同一条）。
// 颜色全程按 sRGB 数值算，和目标画面一致，所以贴图都不做颜色空间转换。
import * as THREE from 'three'
import { RULES } from './rules.js'

const T = RULES.toon
/** 地上晕开的颜色盖住岛的哪一块：size 米见方，中心在原点；pixels 是图有多细。 */
export const FIELD = { size: 15, pixels: 160 }
const NONE = new THREE.DataTexture(new Uint8Array(4), 1, 1)
NONE.needsUpdate = true
/** 所有材质共用的一张晕色图（relay.js 往上画）。 */
export const field = { value: NONE }
const v3 = a => new THREE.Vector3(...a)

const VERT = /* glsl */`
#include <common>
#include <skinning_pars_vertex>
varying vec2 vUv2;
varying vec3 vN;
varying vec3 vP;
uniform float ink;
void main() {
  #include <beginnormal_vertex>
  #include <skinbase_vertex>
  #include <skinnormal_vertex>
  #include <begin_vertex>
  #include <skinning_vertex>
  vUv2 = uv;
  vec4 w = modelMatrix * vec4(transformed, 1.0);
  vec3 n = normalize(mat3(modelMatrix) * objectNormal);
  #ifdef INK
  // 镜头凑近时把外壳往里收；uv.x 是外扩了多少米，0 表示不动
  if (abs(uv.x) > 1e-5) {
    float s = length(modelMatrix[0].xyz);
    float z = max(-(viewMatrix * w).z, 0.0);
    float shrink = 1.0 - clamp(ink * z / (abs(uv.x) * s), 0.0, 1.0);
    w.xyz += n * uv.x * s * shrink;
  }
  #endif
  vN = n;
  vP = w.xyz;
  gl_Position = projectionMatrix * viewMatrix * w;
}`

const FRAG = /* glsl */`
#define INKNESS ${T.quietInk.toFixed(2)}
#define FIELD ${FIELD.size.toFixed(1)}
#define TINT ${RULES.relay.tint.toFixed(2)}
#define PALE ${RULES.relay.pale.toFixed(2)}
#define LOW ${RULES.relay.low[0].toFixed(2)}
#define HIGH ${RULES.relay.low[1].toFixed(2)}
varying vec2 vUv2;
varying vec3 vN;
varying vec3 vP;
uniform sampler2D map;
uniform vec3 tint;
uniform vec3 light;
uniform vec3 dark;
uniform float opacity;
uniform vec3 tone;
uniform float quiet;
uniform sampler2D field;
void main() {
  vec4 c = vec4(tint, opacity);
  #ifdef MAP
  c *= texture2D(map, vUv2);
  #endif
  // 还没涂的：白纸换成淡灰的底色，墨线跟着变浅；quiet 从 1 到 0 就是颜色活过来
  if (quiet > 0.0) {
    float grey = dot(c.rgb, vec3(0.299, 0.587, 0.114));
    // 旁边涂好的东西把颜色染过来一点（贴图是预乘的）
    vec2 at = vP.xz / FIELD + 0.5;
    vec4 wash = texture2D(field, at) * TINT * (1.0 - smoothstep(LOW, HIGH, vP.y)) * step(-0.4, vP.y) * step(abs(at.x - 0.5), 0.5) * step(abs(at.y - 0.5), 0.5);
    vec3 base = tone * (1.0 - wash.a) + mix(wash.rgb, vec3(wash.a), PALE);
    c.rgb = mix(c.rgb, mix(base * INKNESS, base, grey), quiet);
  }
  #ifdef SHADE
  vec3 n = normalize(vN), v = normalize(cameraPosition - vP);
  float h = dot(n, normalize(light)) * 0.5 + 0.5;
  vec3 shade = mix(dark, vec3(1.0), smoothstep(0.10, 0.80, h));
  shade *= 1.0 - ${T.edge.toFixed(3)} * pow(1.0 - clamp(dot(n, v), 0.0, 1.0), ${T.edgePower.toFixed(2)});
  c.rgb *= shade;
  #endif
  gl_FragColor = c;
}`

function make({ map = null, tint = [1, 1, 1], shade = true, ink = false, ...rest }) {
  const defines = {}
  if (map) defines.MAP = 1
  if (shade) defines.SHADE = 1
  if (ink) defines.INK = 1
  return new THREE.ShaderMaterial({
    vertexShader: VERT, fragmentShader: FRAG, defines, side: THREE.FrontSide, toneMapped: false,
    uniforms: { map: { value: map }, tint: { value: v3(tint) }, light: { value: v3(T.light) }, dark: { value: v3(T.dark) }, opacity: { value: 1 }, ink: { value: T.line }, tone: { value: v3([1, 1, 1]) }, quiet: { value: 0 }, field },
    ...rest,
  })
}

const INK = make({ tint: T.ink, shade: false, ink: true })
/** 还没涂的背景用的描边：细一点、浅一点，不抢主角。 */
const SOFT = make({ tint: T.softInk, shade: false, ink: true })
SOFT.uniforms.ink.value = T.softLine

/** 安静（没涂的背景）还是醒目。tone 是安静时的底色。 */
export function hush(root, tone, amount = 1) {
  root.traverse(o => {
    if (!o.isMesh || o.userData.material?.startsWith('shadow_')) return
    if (o.userData.material === 'ink') { o.material = tone ? SOFT : INK; return }
    const u = o.material.uniforms
    u.quiet.value = tone ? amount : 0
    if (tone) u.tone.value.set(...tone)
  })
}

/** 换成卡通材质。name 决定怎么画：ink 描边、shadow_* 影子、paint_* 可涂、其余布景。 */
export function toon(old, blankModel) {
  const name = old.name.replace(/\.\d+$/, '')
  const map = old.map
  if (map) { map.colorSpace = THREE.NoColorSpace; map.needsUpdate = true }
  if (name === 'ink') return INK
  if (name.startsWith('shadow_')) return make({ map, shade: false, transparent: true, depthWrite: false, side: THREE.DoubleSide, name })
  if (name.startsWith('door_glow')) return make({ map, shade: false, side: THREE.DoubleSide, name })
  if (name.startsWith('paint_')) return make({ map: map || null, shade: !blankModel, name })
  const c = old.color ? old.color.clone().convertLinearToSRGB() : new THREE.Color(1, 1, 1)
  return make({ map, tint: map ? [1, 1, 1] : [c.r, c.g, c.b], name })
}

export function setMap(material, texture) {
  material.uniforms.map.value = texture
  if (!material.defines.MAP !== !texture) {
    if (texture) material.defines.MAP = 1; else delete material.defines.MAP
    material.needsUpdate = true
  }
}

/** 一团柔光。flat：平铺在脚下，像聚光灯照着它；否则永远朝着镜头，衬在身后（会飞的）。 */
export function glow(flat) {
  const [r, g, b] = RULES.glow.color.map(v => Math.round(v * 255)), c = document.createElement('canvas')
  c.width = c.height = 128
  const p = c.getContext('2d'), f = p.createRadialGradient(64, 64, 0, 64, 64, 64)
  for (const [t, a] of [[0, 1], [0.45, 0.75], [0.7, 0.3], [1, 0]]) f.addColorStop(t, `rgba(${r},${g},${b},${a})`)
  p.fillStyle = f
  p.fillRect(0, 0, 128, 128)
  const m = { map: new THREE.CanvasTexture(c), transparent: true, depthWrite: false, toneMapped: false }
  const s = flat ? new THREE.Mesh(new THREE.PlaneGeometry(1, 1).rotateX(-Math.PI / 2), new THREE.MeshBasicMaterial(m)) : new THREE.Sprite(new THREE.SpriteMaterial(m))
  s.material.map.colorSpace = THREE.NoColorSpace
  s.renderOrder = 2
  return s
}
