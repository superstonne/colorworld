// 奶白黏土的着色和细描边。暖光冷影、真影子是试玩版先做的，App 的 Toon.metal 还是老样子，等定下来再搬过去。
// 颜色全程按 sRGB 数值算，和目标画面一致，所以贴图都不做颜色空间转换。
import * as THREE from 'three'
import { RULES } from './rules.js'
import { sun } from './light.js'
import { VOLUME as V } from './volume.js'

const T = RULES.toon, L = RULES.light
const glsl = a => `vec3(${a.map(v => v.toFixed(3)).join(', ')})`
/** 地上晕开的颜色盖住岛的哪一块：size 米见方，中心在原点；pixels 是图有多细。 */
export const FIELD = { size: 15, pixels: 160 }
const NONE = new THREE.DataTexture(new Uint8Array(4), 1, 1)
NONE.needsUpdate = true
/** 所有材质共用的一张晕色图（relay.js 往上画）。 */
export const field = { value: NONE }
/** 提前算好的光（volume.js）；baked 是 1 时用它，画面和 App 一样。 */
export const volume = { value: NONE }, baked = { value: 0 }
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
uniform float opacity;
uniform vec3 tone;
uniform float quiet;
uniform sampler2D field;
uniform float mist;
uniform float baked;
uniform sampler2D volume;
/** 查提前算好的光：x 是晒不晒得到太阳，y 是看得到多少天。App 的 Toon.metal 里是同一段。 */
vec2 stored(vec3 p) {
  const vec3 res = vec3(${V.res.map(v => v.toFixed(1)).join(', ')});
  const vec2 tiles = vec2(${V.tiles.map(v => v.toFixed(1)).join(', ')});
  vec3 q = (p - vec3(${V.origin.map(v => v.toFixed(2)).join(', ')})) / vec3(${V.size.map(v => v.toFixed(2)).join(', ')}) * res;
  if (any(lessThan(q, vec3(0.0))) || any(greaterThan(q, res))) return vec2(1.0);
  vec2 cell = clamp(q.xz, vec2(0.5), res.xz - 0.5);
  float y = clamp(q.y - 0.5, 0.0, res.y - 1.0), low = floor(y), high = min(low + 1.0, res.y - 1.0);
  vec2 a = textureLod(volume, (vec2(mod(low, tiles.x), floor(low / tiles.x)) * res.xz + cell) / (tiles * res.xz), 0.0).rg;
  vec2 b = textureLod(volume, (vec2(mod(high, tiles.x), floor(high / tiles.x)) * res.xz + cell) / (tiles * res.xz), 0.0).rg;
  return mix(a, b, y - low);
}
uniform highp sampler2DShadow sunMap;
uniform mat4 sunMatrix;
/** 这里晒不晒得到太阳，1 是全晒到。在影子图上看一圈，边缘才软。 */
float sunny(vec3 n) {
  vec3 q = (sunMatrix * vec4(vP + n * 0.05, 1.0)).xyz;
  bool outside = any(greaterThan(abs(q - 0.5), vec3(0.5)));
  float s = 0.0;
  for (int i = 0; i < 24; i++) {
    float r = sqrt((float(i) + 0.5) / 24.0) * ${(L.soft / L.reach / 2).toFixed(5)}, a = float(i) * 2.39996;
    s += textureLod(sunMap, vec3(q.xy + r * vec2(cos(a), sin(a)), q.z - 0.002), 0.0);
  }
  return outside ? 1.0 : s / 24.0;
}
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
  vec2 light = baked > 0.5 ? stored(vP + n * 0.14) : vec2(1.0);
  float up = n.y * 0.5 + 0.5, sun = smoothstep(-0.15, 0.75, dot(n, normalize(${glsl(L.sun)}))) * (baked > 0.5 ? smoothstep(0.08, 0.92, light.x) : sunny(n));
  vec3 shade = mix(mix(${glsl(T.shadeDown)}, ${glsl(T.shadeUp)}, up), ${glsl(T.lit)}, sun);
  shade += ${T.rim.toFixed(3)} * up * pow(1.0 - clamp(dot(n, v), 0.0, 1.0), 3.0);
  c.rgb *= shade;
  if (baked > 0.5) c.rgb *= mix(vec3(0.62, 0.56, 0.68), vec3(1.0), smoothstep(0.05, 0.72, light.y));
  #endif
  // 远处和岛底下的云慢慢化进空气里，近景才跳得出来
  float round = smoothstep(8.0, 17.0, length(vP.xz)) * 0.3;
  float far = baked > 0.5 ? round : smoothstep(${L.mist[0].toFixed(1)}, ${L.mist[1].toFixed(1)}, distance(cameraPosition, vP)) * ${L.mist[2].toFixed(2)};
  c.rgb = mix(c.rgb, ${glsl(L.haze)}, max(far, (1.0 - smoothstep(-3.2, -0.5, vP.y)) * 0.7) * mist * mix(${L.proud.toFixed(2)}, 1.0, quiet));
  gl_FragColor = c;
}`

function make({ map = null, tint = [1, 1, 1], shade = true, ink = false, ...rest }) {
  const defines = {}
  if (map) defines.MAP = 1
  if (shade) defines.SHADE = 1
  if (ink) defines.INK = 1
  return new THREE.ShaderMaterial({
    vertexShader: VERT, fragmentShader: FRAG, defines, side: THREE.FrontSide, toneMapped: false,
    uniforms: { map: { value: map }, tint: { value: v3(tint) }, opacity: { value: 1 }, ink: { value: T.line }, tone: { value: v3([1, 1, 1]) }, quiet: { value: 0 }, field, volume, baked, mist: { value: 1 }, sunMap: sun.map, sunMatrix: sun.matrix },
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

/** 天空、太阳、月亮、星星、云本来就在远处，不再加空气感。 */
export function clear(root) { root.traverse(o => { if (o.material?.uniforms?.mist && o.userData.material !== 'ink') o.material.uniforms.mist.value = 0 }) }

/** 换成卡通材质。name 决定怎么画：ink 描边、shadow_* 影子、paint_* 可涂、其余布景。 */
export function toon(old, blankModel) {
  const name = old.name.replace(/\.\d+$/, '')
  const map = old.map
  if (map) { map.colorSpace = THREE.NoColorSpace; map.needsUpdate = true }
  if (name === 'ink') return INK
  if (name.startsWith('shadow_')) { // 有真影子了，原来画好的影子片淡一点，只管贴地
    const m = make({ map, shade: false, transparent: true, depthWrite: false, side: THREE.DoubleSide, name })
    m.uniforms.opacity.value = T.contact
    m.uniforms.mist.value = 0
    return m
  }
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
