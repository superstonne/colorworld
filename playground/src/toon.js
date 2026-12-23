// 卡通着色和黑线描边。公式移植自 ios/ColorWorld/World/Toon.metal（和 Blender 预览 toon.py 同一条）。
// 颜色全程按 sRGB 数值算，和目标画面一致，所以贴图都不做颜色空间转换。
import * as THREE from 'three'
import { RULES } from './rules.js'

const T = RULES.toon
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
varying vec2 vUv2;
varying vec3 vN;
varying vec3 vP;
uniform sampler2D map;
uniform vec3 tint;
uniform vec3 light;
uniform vec3 dark;
uniform float opacity;
void main() {
  vec4 c = vec4(tint, opacity);
  #ifdef MAP
  c *= texture2D(map, vUv2);
  #endif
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
    uniforms: { map: { value: map }, tint: { value: v3(tint) }, light: { value: v3(T.light) }, dark: { value: v3(T.dark) }, opacity: { value: 1 }, ink: { value: T.line } },
    ...rest,
  })
}

const INK = make({ tint: [28 / 255, 28 / 255, 30 / 255], shade: false, ink: true })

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
