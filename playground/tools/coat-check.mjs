// 毛的算式有两份：App 的 CoatShared.h 和电脑上看样子的 fur-page.js。把 App 那份翻成浏览器的写法，编一遍，再和另一份逐点比。
// node tools/coat-check.mjs   没有苹果电脑时先用它查语法和漏改；真正的编译还是在云端。
import fs from 'node:fs'
import path from 'node:path'
import { chromium } from 'playwright-core'
import { APP } from '../test/play.mjs'
let h = fs.readFileSync(path.join(APP, '../ios/ColorWorld/World/CoatShared.h'), 'utf8').replace(/\r/g, '')
h = h.slice(h.indexOf('static float3 coatSun'), h.lastIndexOf('#endif'))
if (!/if \(gap\) \{ discard_fragment\(\); \}/.test(h)) throw new Error('镂空的地方要 discard_fragment，只写透明会露出 3D 画面后面的蓝色')
h = h.replace(/discard_fragment\(\);/g, '').replace(/thread float4 &/g, 'inout vec4 ').replace(/params\.material_constants\(\)\.opacity_threshold\(\)/g, '(0.25 + 5.0 / 256.0)')
h = h.replace(/realitykit::surface_parameters params/g, 'int params').replace(/params\.geometry\(\)\.(\w+)\(\)/g, 'g_$1').replace(/params\.surface\(\)\.set_(\w+)\(/g, 's_$1(')
  .replace(/params\.textures\(\)\.base_color\(\)\.sample\(s, (.*), level\(0\.0\)\)\.rgb/g, 'near6($1)').replace(/constexpr sampler[^\n]*\n/g, '\n').replace(/\bstatic /g, '').replace(/(\d)h\b/g, '$1')
  .replace(/\b(half|float)([234])\b/g, 'vec$2').replace(/\bhalf\b/g, 'float').replace(/\bfmod\b/g, 'mod').replace(/\batan2\b/g, 'atan').replace(/pow\(max\(near, 0\.0\), 1\.0 \/ 2\.2\)/g, 'pow(max(near, 0.0), vec3(1.0 / 2.2))')
const js = fs.readFileSync(path.join(APP, 'tools/fur-page.js'), 'utf8').replace(/\r/g, ''), a = js.indexOf('const FUR = `') + 13
let web = js.slice(a, js.indexOf('`', a)).replace(/varying[^\n]*\n/, '')
for (const n of ['furHash', 'furStrand', 'furTone', 'furMouth', 'furGlow', 'furNose']) web = web.replaceAll(n, 'w_' + n)
const PRE = `#version 300 es
precision highp float; precision highp int; in vec2 at; out vec4 o; uniform float seed, which;
vec3 g_normal, g_view_direction; vec2 g_uv0; vec4 g_custom_attribute;
float saturate(float x) { return clamp(x, 0.0, 1.0); }
void s_opacity(float x) {} void s_base_color(vec3 x) {} void s_emissive_color(vec3 x) {} vec3 near6(vec2 p) { return vec3(0.5); }
#line 1
`
const MAIN = `
void main() {
  vec3 paint = vec3(0.2 + 0.7 * at.x, 0.3 + 0.4 * at.y, 0.25); vec3 sun = normalize(vec3(-0.62, 0.8, 0.42));
  g_normal = normalize(vec3(at - 0.5, 0.45)); g_view_direction = normalize(vec3(0.2, 0.1, 1.0)); g_uv0 = at; g_custom_attribute = vec4(at * 2.0 - 1.0, 0.03, 0.04);
  vec3 n = g_normal, v = g_view_direction, mine, theirs; vec4 tip = vec4(at, seed, 1.0);
  if (which < 0.5) { tip.w = 1.0 + 2.0 * 8.0; vec4 under = vec4(at, seed, 2.0 * 1.0); vec2 p = furThread(0, tip), q = w_furStrand(tip.xy, seed); if (furThread(0, under).x > 0.0 || tip.w != 1.0) p = vec2(9.0); furGap(0, p); mine = vec3(p, 0.0); theirs = vec3(q, 0.0); }
  else if (which < 1.5) { mine = furSeen(0, paint, tip, 0.3); theirs = w_furTone(paint, tip.xy, 0.3, seed); }
  else if (which < 2.5) { tip.z = 128.0; vec3 c = at.x > 0.5 ? vec3(0.9, 0.35, 0.35) : vec3(0.1); mine = furSeen(0, c, tip, 0.0); theirs = w_furMouth(c, at.x, at.y, n, v, sun); }
  else if (which < 3.5) { mine = furLit(0, paint * 0.8, paint, tip); theirs = w_furGlow(paint * 0.8, paint, n, v, sun, 1.0, at.y); }
  else if (which < 4.5) { tip.z = 96.0; mine = furLit(0, vec3(0.15), paint, tip); theirs = w_furNose(vec3(0.15), n, v, sun); }
  else { mine = eyeSeen(0, paint); theirs = mine; }
  vec3 d = abs(mine - theirs); o = vec4(max(d.x, max(d.y, d.z)) * 8.0, mine.x * 0.5, 0.0, 1.0);
}`
const browser = await chromium.launch({ channel: 'chrome', headless: true })
try {
  const page = await browser.newPage(), got = await page.evaluate(src => {
    const c = document.createElement('canvas'); c.width = c.height = 256
    const gl = c.getContext('webgl2'), make = (t, s) => { const x = gl.createShader(t); gl.shaderSource(x, s); gl.compileShader(x); if (!gl.getShaderParameter(x, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(x)); return x }
    const p = gl.createProgram(); gl.attachShader(p, make(gl.VERTEX_SHADER, `#version 300 es\nout vec2 at; void main() { vec2 q = vec2(gl_VertexID & 1, gl_VertexID >> 1) * 2.0; at = q; gl_Position = vec4(q * 2.0 - 1.0, 0.0, 1.0); }`)); gl.attachShader(p, make(gl.FRAGMENT_SHADER, src)); gl.linkProgram(p)
    if (!gl.getProgramParameter(p, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(p))
    gl.useProgram(p)
    return ['镂空', '毛色', '嘴', '毛边光', '鼻头', '眼珠（只编译）'].map((name, k) => {
      let worst = 0, some = 0
      for (const seed of k < 2 ? [0, 7, 19, 31] : [16]) {
        gl.uniform1f(gl.getUniformLocation(p, 'seed'), seed); gl.uniform1f(gl.getUniformLocation(p, 'which'), k); gl.drawArrays(gl.TRIANGLES, 0, 3)
        const d = new Uint8Array(256 * 256 * 4); gl.readPixels(0, 0, 256, 256, gl.RGBA, gl.UNSIGNED_BYTE, d)
        for (let i = 0; i < d.length; i += 4) { worst = Math.max(worst, d[i] / 255 / 8); if (d[i + 1]) some++ }
      }
      return { name, worst, some }
    })
  }, PRE + web + h + MAIN)
  for (const { name, worst, some } of got) console.log(`${name}：最多差 ${worst.toFixed(4)}，画了 ${some} 个点`)
  if (got.some(g => g.worst > 0.004 || !g.some)) { console.error('两份画法对不上'); process.exitCode = 1 }
} finally { await browser.close() }
