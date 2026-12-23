// 一张涂色纸：白纸 + 填色 + 画笔 + 墨线，合成后就是模型的贴图。对应 App 的 PaperEngine.swift。
// regions.png 每块一种纯色，纯黑是元素外面，和 build-world.py 的读法一样。
import * as THREE from 'three'

export const W = 1600, H = 1200
const TW = 1024, TH = 768 // 贴图用小一点的，省显存

/** 取自 App 的 Palette.swift。 */
export const COLORS = ['#ff3b30', '#ff9f0a', '#ffd60a', '#8fd14f', '#34c759', '#5ac8fa', '#0a84ff', '#a259e6', '#ff8fa3', '#ffd9b8', '#a2845e', '#8e8e93', '#1c1c1e', '#ffffff',
  '#ffb3ba', '#ffcba4', '#fff3a3', '#a8e6cf', '#c9b6f2', '#ff6fae', '#ff7f6b', '#40d0c2', '#1e7a3c', '#6b4226']

export function canvas(w, h) {
  const c = document.createElement('canvas')
  c.width = w
  c.height = h
  return c
}
const rgb = hex => [1, 3, 5].map(i => parseInt(hex.slice(i, i + 2), 16))

async function bitmap(url) {
  const r = await fetch(url)
  if (!r.ok) throw new Error(`读不到 ${url}`)
  return createImageBitmap(await r.blob(), { colorSpaceConversion: 'none', premultiplyAlpha: 'none' })
}

export class Paper {
  constructor(base, id) {
    this.id = id
    this.url = `${base}/paint/${id}`
    /** 色块颜色（整数）→ 孩子选的颜色 */
    this.fills = new Map()
    this.brush = null
    this.target = canvas(TW, TH)
    this.texture = new THREE.CanvasTexture(this.target)
    Object.assign(this.texture, { flipY: false, colorSpace: THREE.NoColorSpace, anisotropy: 4 })
  }

  async loadLines() {
    this.lines = await bitmap(`${this.url}/lines.png`)
    return this
  }

  /** 每个像素属于哪块：{key: Uint32Array, list: [{key, n}]} */
  async regions() {
    if (this.map) return this.map
    const c = canvas(W, H), g = c.getContext('2d', { willReadFrequently: true })
    g.drawImage(await bitmap(`${this.url}/regions.png`), 0, 0)
    const d = g.getImageData(0, 0, W, H).data, key = new Uint32Array(W * H), count = new Map()
    for (let i = 0; i < key.length; i++) {
      const k = (d[i * 4] << 16) | (d[i * 4 + 1] << 8) | d[i * 4 + 2]
      key[i] = k
      count.set(k, (count.get(k) || 0) + 1)
    }
    count.delete(0)
    this.map = { key, list: [...count].map(([k, n]) => ({ key: k, n })).sort((a, b) => b.n - a.n) }
    return this.map
  }

  /** 填色图层；只在填色变了以后重算。 */
  fillLayer() {
    if (!this.fills.size) return null
    if (this.layer) return this.layer
    const { key } = this.map, c = canvas(W, H), g = c.getContext('2d'), im = g.createImageData(W, H), out = new Uint32Array(im.data.buffer), table = new Map()
    for (const [k, hex] of this.fills) { const [r, gg, b] = rgb(hex); table.set(k, (255 << 24) | (b << 16) | (gg << 8) | r) }
    let last = -1, value = 0
    for (let i = 0; i < key.length; i++) {
      if (key[i] !== last) { last = key[i]; value = table.get(last) || 0 }
      out[i] = value
    }
    g.putImageData(im, 0, 0)
    return this.layer = c
  }

  fill(key, hex) {
    if (hex) this.fills.set(key, hex); else this.fills.delete(key)
    this.layer = null
  }

  clear() {
    this.fills.clear()
    this.brush = null
    this.layer = null
  }

  brushLayer() { return this.brush ||= canvas(W, H) }

  drawTo(g, w, h) {
    g.fillStyle = '#fff'
    g.fillRect(0, 0, w, h)
    for (const layer of [this.fillLayer(), this.brush, this.lines]) if (layer) g.drawImage(layer, 0, 0, w, h)
  }

  /** 合成到模型贴图。 */
  commit() {
    const g = this.target.getContext('2d')
    g.imageSmoothingQuality = 'high'
    this.drawTo(g, TW, TH)
    this.texture.needsUpdate = true
  }

  /** 自动涂好：每块一种颜色，由随机数决定。涂完扔掉色块图省内存。 */
  async auto(rng) {
    const { list } = await this.regions()
    this.clear()
    const bright = COLORS.filter(c => !['#1c1c1e', '#ffffff', '#8e8e93'].includes(c))
    for (const r of list) this.fill(r.key, rng.pick(bright))
    this.commit()
    this.map = null
    this.layerOnly()
  }
  layerOnly() { this.brush = null }
}
