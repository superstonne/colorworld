// 奶白黏土的光：一盏暖色主光带柔影、偏蓝紫的背光面、缝隙里的暗（AO）。
// 每帧三步：从太阳那边拍一张深度（影子）→ 照常画世界 → 整个画面上补一层缝隙里的暗。
import * as THREE from 'three'
import { RULES } from './rules.js'

const L = RULES.light, v3 = a => new THREE.Vector3(...a)

/** 所有卡通材质共用的：影子图，和把世界坐标变成影子图坐标的矩阵（toon.js 里用）。 */
export const sun = { map: { value: null }, matrix: { value: new THREE.Matrix4() } }

/** 从太阳那边看过来的镜头，正好罩住整座岛。 */
const eye = new THREE.OrthographicCamera(-L.reach, L.reach, L.reach, -L.reach, 1, L.reach * 4)
eye.position.copy(v3(L.sun).normalize().multiplyScalar(L.reach * 2))
eye.lookAt(0, 0, 0)
eye.updateMatrixWorld()
sun.matrix.value.makeScale(0.5, 0.5, 0.5).setPosition(0.5, 0.5, 0.5).multiply(eye.projectionMatrix).multiply(eye.matrixWorldInverse)

const shade = new THREE.WebGLRenderTarget(L.pixels, L.pixels)
shade.depthTexture = new THREE.DepthTexture(L.pixels, L.pixels)
shade.depthTexture.compareFunction = THREE.LessEqualCompare // 硬件比较，影子边缘才是顺滑的
shade.depthTexture.minFilter = shade.depthTexture.magFilter = THREE.LinearFilter
sun.map.value = shade.depthTexture
export const solid = new THREE.MeshBasicMaterial({ colorWrite: false, side: THREE.DoubleSide })

const VERT = 'varying vec2 at; void main() { at = uv; gl_Position = vec4(position.xy, 0.0, 1.0); }'
const screen = (fragmentShader, uniforms) => new THREE.ShaderMaterial({ vertexShader: VERT, fragmentShader, uniforms, toneMapped: false, depthTest: false, depthWrite: false })

/** 每个点往四周看一圈，被旁边的东西围住越多越暗。 */
const crease = screen(/* glsl */`
#include <packing>
varying vec2 at;
uniform sampler2D depth;
uniform vec2 grain, lens, range;
vec3 place(vec2 p) {
  p = (floor(p / grain) + 0.5) * grain; // 对准深度图的格子中心：半大小的画面正好落在格子缝上，不对准会出条纹
  float z = -perspectiveDepthToViewZ(textureLod(depth, p, 0.0).x, range.x, range.y);
  return vec3((p * 2.0 - 1.0) * lens * z, -z);
}
void main() {
  vec3 p = place(at);
  vec2 pixel = grain * 2.0; // 隔两个点量朝向，深度的精度才够
  gl_FragColor = vec4(1.0);
  if (-p.z > ${L.far.toFixed(1)}) return;
  vec3 r = place(at + vec2(pixel.x, 0.0)) - p, l = p - place(at - vec2(pixel.x, 0.0));
  vec3 u = place(at + vec2(0.0, pixel.y)) - p, d = p - place(at - vec2(0.0, pixel.y));
  vec3 n = normalize(cross(abs(r.z) < abs(l.z) ? r : l, abs(u.z) < abs(d.z) ? u : d));
  float turn = fract(52.98 * fract(dot(gl_FragCoord.xy, vec2(0.0671, 0.00584)))) * 6.283, dark = 0.0;
  for (int i = 0; i < 20; i++) {
    float reach = i < 10 ? ${L.creases[0].toFixed(2)} : ${L.creases[1].toFixed(2)};
    float a = float(i) * 2.39996 + turn;
    vec2 q = at + vec2(cos(a), sin(a)) * sqrt((mod(float(i), 10.0) + 0.5) / 10.0) * reach / (lens * -p.z) * 0.5;
    vec3 v = place(q) - p;
    float far = length(v) + 1e-4;
    dark += max(0.0, dot(v / far, n) - 0.12) * (1.0 - smoothstep(reach * 0.7, reach * 1.4, far));
  }
  gl_FragColor = vec4(vec3(clamp(1.0 - dark / 10.0 * ${L.creaseDark.toFixed(2)}, 0.0, 1.0)), 1.0);
}`, { depth: { value: null }, grain: { value: new THREE.Vector2() }, lens: { value: new THREE.Vector2() }, range: { value: new THREE.Vector2() } })

const blur = screen(/* glsl */`
varying vec2 at;
uniform sampler2D map;
uniform vec2 stride;
void main() {
  float sum = 0.0, all = 0.0;
  for (int i = -4; i <= 4; i++) { float w = exp(-float(i * i) / 8.0); sum += textureLod(map, at + stride * float(i), 0.0).r * w; all += w; }
  gl_FragColor = vec4(vec3(sum / all), 1.0);
}`, { map: { value: null }, stride: { value: new THREE.Vector2() } })

const finish = screen(/* glsl */`
varying vec2 at;
uniform sampler2D map, dark;
void main() {
  vec3 tint = vec3(${L.creaseTint.map(v => v.toFixed(2)).join(', ')});
  gl_FragColor = vec4(texture2D(map, at).rgb * mix(tint, vec3(1.0), texture2D(dark, at).r), 1.0);
}`, { map: { value: null }, dark: { value: null } })

const sheet = new THREE.Mesh(new THREE.PlaneGeometry(2, 2)), stage = new THREE.Scene(), flat = new THREE.OrthographicCamera(-1, 1, 1, -1, 0, 1)
sheet.frustumCulled = false
stage.add(sheet)

/** 不投影子的：描边外壳、原来的影子片、柔光，还有天上的和远山。 */
const NO_SHADOW = /^(sky|sun|moon|star|cloud|mountain)/
export const casts = o => {
  if (!o.isMesh || !o.userData.material || o.userData.material === 'ink' || o.userData.material.startsWith('shadow_') || o.userData.material.startsWith('door_glow')) return false
  while (o && !o.userData.element) o = o.parent
  return !o || !NO_SHADOW.test(o.userData.element.id)
}

/** 代替 renderer.render 画世界。 */
export class Light {
  constructor(renderer, world) {
    this.renderer = renderer
    this.world = world
    this.hidden = []
    world.scene.traverse(o => { if ((o.isMesh || o.isSprite) && !casts(o)) this.hidden.push(o) })
    const target = o => new THREE.WebGLRenderTarget(1, 1, { depthBuffer: false, ...o })
    this.picture = target({ depthBuffer: true, samples: 4 })
    this.picture.depthTexture = new THREE.DepthTexture(1, 1, THREE.FloatType)
    this.dark = [target(), target()]
  }

  shadow() {
    const { renderer: r, world: { scene } } = this, back = scene.background
    // 柔光是后来才加进来的精灵和薄片，每次都重新看一眼
    const off = [...this.hidden, ...Object.values(this.world.glows)].filter(o => o.visible)
    for (const o of off) o.visible = false
    scene.background = null
    scene.overrideMaterial = solid
    r.setRenderTarget(shade)
    r.clear()
    r.render(scene, eye)
    scene.overrideMaterial = null
    scene.background = back
    for (const o of off) o.visible = true
  }

  pass(material, target) {
    sheet.material = material
    this.renderer.setRenderTarget(target)
    this.renderer.render(stage, flat)
  }

  render() {
    if (this.plain) { if (!this.once) { this.once = true; this.shadow() } this.renderer.setRenderTarget(null); this.renderer.render(this.world.scene, this.world.camera); return } // 网址加 baked=1：用提前算好的光，和 App 一样
    const { renderer: r, picture, dark, world: { scene, camera } } = this, { width: w, height: h } = r.domElement
    if (picture.width !== w || picture.height !== h) {
      picture.setSize(w, h)
      for (const t of dark) t.setSize(Math.ceil(w / 2), Math.ceil(h / 2)) // 缝隙里的暗本来就是糊的，一半大小就够
    }
    this.shadow()
    r.setRenderTarget(picture)
    r.render(scene, camera)
    const c = crease.uniforms, tall = Math.tan(camera.fov * Math.PI / 360)
    c.depth.value = picture.depthTexture
    c.grain.value.set(1 / w, 1 / h)
    c.lens.value.set(tall * camera.aspect, tall)
    c.range.value.set(camera.near, camera.far)
    this.pass(crease, dark[0])
    for (const [from, to, x, y] of [[0, 1, 2 / w, 0], [1, 0, 0, 2 / h]]) {
      blur.uniforms.map.value = dark[from].texture
      blur.uniforms.stride.value.set(x, y)
      this.pass(blur, dark[to])
    }
    finish.uniforms.map.value = picture.texture
    finish.uniforms.dark.value = dark[0].texture
    this.pass(finish, null)
  }
}
