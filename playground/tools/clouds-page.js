// 在网页里画一整圈的云（tools/bake-clouds.mjs 打开）：天上摆三十几朵，每朵是一堆圆球加上毛茸茸的边，沿着视线一步步量有多厚、晒到多少太阳。
import * as THREE from 'three'
import { RULES, Rng } from '/src/rules.js'

const NOISE = /* glsl */`
float hash(vec3 p) { p = fract(p * 0.3183099 + 0.1); p *= 17.0; return fract(p.x * p.y * p.z * (p.x + p.y + p.z)); }
float noise(vec3 x) {
  vec3 i = floor(x), f = fract(x);
  f = f * f * (3.0 - 2.0 * f);
  return mix(mix(mix(hash(i), hash(i + vec3(1, 0, 0)), f.x), mix(hash(i + vec3(0, 1, 0)), hash(i + vec3(1, 1, 0)), f.x), f.y),
             mix(mix(hash(i + vec3(0, 0, 1)), hash(i + vec3(1, 0, 1)), f.x), mix(hash(i + vec3(0, 1, 1)), hash(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}`

const BALLS = 9
// 这两朵（第几圈 第几朵）前后叠着，两边正好对齐，看着像块方砖：两头的圆球压低、收小，堆高的地方错开
const SQUARE = new Map([['0 6', -0.3], ['1 7', 0.25]])
/** 每朵云：在哪、多大、几个圆球。近的在前。角度是从岛上看过去的高低。 */
function sky() {
  const rng = new Rng(20), list = []
  for (const [ring, [count, low, high, big, small]] of [[9, 3, 15, 22, 13], [11, -14, 0, 21, 12], [12, -34, -17, 19, 11], [8, -58, -38, 17, 10]].entries()) for (let i = 0; i < count; i++) {
    const a = (i + rng.range(-0.3, 0.3) + (low < -15 ? 0.5 : 0)) / count * Math.PI * 2, b = rng.range(low, high) * Math.PI / 180, far = rng.range(78, 112), r = rng.range(small, big)
    const c = new THREE.Vector3(Math.sin(a) * Math.cos(b), Math.sin(b), -Math.cos(a) * Math.cos(b)).multiplyScalar(far), side = new THREE.Vector3(Math.cos(a), 0, Math.sin(a)), deep = new THREE.Vector3(Math.sin(a), 0, -Math.cos(a))
    const balls = []
    for (let k = 0; k < BALLS; k++) {
      const x = k / (BALLS - 1) * 2 - 1 + rng.range(-0.1, 0.1), top = Math.max(0, 1 - x * x) ** 0.7, q = r * (0.22 + 0.26 * top) * rng.range(0.85, 1.2)
      const lift = rng.range(-0.3, 0.3), high = rng.range(0, 0.42), slim = SQUARE.has(`${ring} ${i}`), mound = Math.max(0, 1 - (x - (SQUARE.get(`${ring} ${i}`) ?? 0)) ** 2)
      const size = slim ? r * (0.2 + 0.27 * mound) * (0.94 + 0.12 * (k % 2)) : q, up = slim ? size * 0.35 + r * 0.22 * mound ** 1.6 : q * 0.55 + high * r * top
      balls.push(new THREE.Vector4(...c.clone().addScaledVector(side, x * r * (slim ? 1.08 : 1)).addScaledVector(deep, lift * r).add(new THREE.Vector3(0, up, 0)).toArray(), size))
    }
    list.push({ c: new THREE.Vector4(c.x, c.y + r * 0.25, c.z, r * 1.45), base: c.y, balls, far })
  }
  return list.sort((a, b) => a.far - b.far)
}

export function drawClouds(renderer, w = 4096, h = 2048) {
  const list = sky()
  const m = new THREE.ShaderMaterial({ depthTest: false, uniforms: { cloud: { value: list.map(c => c.c) }, base: { value: list.map(c => c.base) }, ball: { value: list.flatMap(c => c.balls) } }, vertexShader: 'varying vec2 at; void main() { at = uv; gl_Position = vec4(position.xy, 0.0, 1.0); }',
    fragmentShader: /* glsl */`
#define CLOUDS ${list.length}
#define BALLS ${BALLS}
varying vec2 at;
uniform vec4 cloud[CLOUDS]; uniform float base[CLOUDS]; uniform vec4 ball[${list.length * BALLS}];
${NOISE}
float puff(vec3 p) { float s = 0.0, a = 0.5; for (int i = 0; i < 5; i++) { s += a * (1.0 - abs(noise(p) * 2.0 - 1.0)); p = p * 2.13 + 11.3; a *= 0.5; } return s; }
float thick(vec3 p, int i, bool rough) {
  float near = 9.0;
  for (int k = 0; k < BALLS; k++) { vec4 b = ball[i * BALLS + k]; near = min(near, length(p - b.xyz) / b.w); }
  if (near > 1.5) return 0.0;
  float fluff = rough ? noise(p * 0.32) * 0.9 + 0.05 : puff(p * 0.2);
  float d = 1.0 - near + (fluff - 0.58) * 0.85;
  return clamp(d * 3.0, 0.0, 1.0) * smoothstep(-2.0, 1.2, p.y - base[i] + (fluff - 0.5) * 2.0);
}
void main() {
  float a = (at.x - 0.5) * 6.28318, b = (at.y - 0.5) * 3.14159;
  vec3 d = vec3(sin(a) * cos(b), sin(b), -cos(a) * cos(b)), sun = normalize(vec3(${RULES.light.sun.map(v => v.toFixed(3)).join(', ')}));
  vec3 sum = vec3(0.0); float left = 1.0, jitter = hash(vec3(gl_FragCoord.xy, 1.0));
  for (int i = 0; i < CLOUDS; i++) {
    float m = dot(cloud[i].xyz, d), e = dot(cloud[i].xyz, cloud[i].xyz) - m * m, r = cloud[i].w;
    if (m < 0.0 || e > r * r || left < 0.01) continue;
    float half_ = sqrt(r * r - e), step_ = half_ * 2.0 / 44.0, t = m - half_ + jitter * step_;
    for (int s = 0; s < 44; s++, t += step_) {
      vec3 p = d * t;
      float k = thick(p, i, false);
      if (k < 0.01) continue;
      float shade = 0.0;
      for (int j = 1; j <= 5; j++) shade += thick(p + sun * float(j) * r * 0.09, i, true) * r * 0.09;
      float lit = exp(-shade * 0.30), up = clamp((p.y - base[i]) / (r * 0.8), 0.0, 1.0);
      vec3 c = mix(mix(vec3(0.60, 0.70, 0.87), vec3(0.78, 0.85, 0.96), up), vec3(1.04, 1.01, 0.965), lit);
      c = mix(c, vec3(0.72, 0.87, 0.985), smoothstep(75.0, 130.0, t) * 0.45);
      float o = 1.0 - exp(-k * step_ * 0.75);
      sum += left * o * c; left *= 1.0 - o;
      if (left < 0.01) break;
    }
  }
  gl_FragColor = vec4(min(sum, 1.0), 1.0 - left);
}` })
  const scene = new THREE.Scene(), sheet = new THREE.Mesh(new THREE.PlaneGeometry(2, 2), m), cam = new THREE.OrthographicCamera(-1, 1, 1, -1, 0, 1)
  sheet.frustumCulled = false
  scene.add(sheet)
  const t = new THREE.WebGLRenderTarget(w, h, { depthBuffer: false }), data = new Uint8Array(w * h * 4)
  // 一条一条画，显卡不会卡死
  t.scissorTest = true
  const auto = renderer.autoClear
  renderer.autoClear = false
  for (let y = 0; y < h; y += 64) { t.scissor.set(0, y, w, 64); renderer.setRenderTarget(t); renderer.render(scene, cam); renderer.readRenderTargetPixels(t, 0, y, w, 64, data.subarray(y * w * 4, (y + 64) * w * 4)) }
  renderer.setRenderTarget(null)
  renderer.autoClear = auto
  // 第一行是正上方；上半张放颜色，下半张放多厚。原样交回去，由 bake-clouds.mjs 存
  const out = new Uint8Array(w * h * 6)
  for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
    const i = ((h - 1 - y) * w + x) * 4, o = (y * w + x) * 3, k = o + w * h * 3
    out[o] = data[i]; out[o + 1] = data[i + 1]; out[o + 2] = data[i + 2]
    out[k] = out[k + 1] = out[k + 2] = data[i + 3]
  }
  return out
}
