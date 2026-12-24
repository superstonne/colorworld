// 涂色画板：油漆桶按色块填，画笔只画在点下去的那一块里（和 App 一样不会涂出线）。
import { COLORS, H, W, canvas } from './paper.js'

const $ = document.getElementById('board')

export class Board {
  constructor(onDone, onCancel) {
    this.onDone = onDone
    this.onCancel = onCancel
    this.color = COLORS[0]
    this.tool = 'fill'
    this.size = 44
    $.innerHTML = `<div class="paper"><canvas width="${W}" height="${H}"></canvas></div>
      <div class="tools"><h2></h2>
      <div class="row" data-tools><button data-tool="fill" aria-label="油漆桶">🎨</button><button data-tool="brush" aria-label="画笔">🖌️</button><button data-tool="erase" aria-label="橡皮">🧽</button></div>
      <label aria-label="粗细">● <input type="range" min="12" max="140" value="${this.size}"></label>
      <div class="colors">${COLORS.map(c => `<button data-color="${c}" style="background:${c}" aria-label="颜色 ${c}"></button>`).join('')}</div>
      <div class="row"><button data-do="undo" aria-label="撤销">↩️</button><button data-do="clear" aria-label="清空">🧻</button></div>
      <button class="main" data-do="done" aria-label="画好了">✓</button><button data-do="cancel" aria-label="不画了">✕</button></div>`
    this.canvas = $.querySelector('canvas')
    this.g = this.canvas.getContext('2d')
    $.querySelector('input').oninput = e => { this.size = +e.target.value }
    $.onclick = e => {
      const d = e.target.dataset
      if (d.tool) this.tool = d.tool
      if (d.color) { this.color = d.color; if (this.tool === 'erase') this.tool = 'fill' }
      if (d.do) this[d.do]()
      this.mark()
    }
    this.canvas.onpointerdown = e => this.down(e)
    this.canvas.onpointermove = e => this.move(e)
    this.canvas.onpointerup = this.canvas.onpointercancel = () => { this.stroke = null }
    addEventListener('keydown', e => {
      if ($.hidden) return
      if (e.key === 'Escape') this.cancel()
      if (e.key === 'z' && (e.ctrlKey || e.metaKey)) this.undo()
    })
    this.mark()
  }

  mark() {
    $.querySelectorAll('[data-tool]').forEach(b => b.classList.toggle('on', b.dataset.tool === this.tool))
    $.querySelectorAll('[data-color]').forEach(b => b.classList.toggle('on', b.dataset.color === this.color))
  }

  async open(paper, title) {
    this.paper = paper
    await paper.regions()
    this.history = []
    this.start = this.save()
    $.querySelector('h2').textContent = title
    $.hidden = false
    this.draw()
  }

  save() {
    const { paper } = this
    let brush = null
    if (paper.brush) { brush = canvas(W, H); brush.getContext('2d').drawImage(paper.brush, 0, 0) }
    return { fills: new Map(paper.fills), brush }
  }
  restore(s) {
    this.paper.fills = new Map(s.fills)
    this.paper.brush = s.brush
    this.paper.layer = null
    this.draw()
  }
  remember() { this.history.push(this.save()); if (this.history.length > 12) this.history.shift() }

  draw() { this.paper.drawTo(this.g, W, H) }
  at(e) {
    const r = this.canvas.getBoundingClientRect()
    return [(e.clientX - r.left) / r.width * W, (e.clientY - r.top) / r.height * H]
  }
  /** 点到的色块；点在元素外面时找 24 像素内最近的一块。 */
  region(x, y) {
    const { key } = this.paper.map, at = (a, b) => a >= 0 && b >= 0 && a < W && b < H ? key[(b | 0) * W + (a | 0)] : 0
    let k = at(x, y)
    for (let r = 4; !k && r <= 24; r += 4) for (let a = 0; !k && a < 8; a++) k = at(x + Math.cos(a * Math.PI / 4) * r, y + Math.sin(a * Math.PI / 4) * r)
    return k
  }

  down(e) {
    const [x, y] = this.at(e), k = this.region(x, y)
    if (!k) return
    this.remember()
    if (this.tool === 'fill') { this.paper.fill(k, this.color); this.draw(); return }
    this.canvas.setPointerCapture(e.pointerId)
    if (this.mask?.k !== k || this.mask.paper !== this.paper) this.mask = { k, paper: this.paper, c: this.maskOf(k) }
    this.stroke = [x, y]
    this.line(x, y)
  }
  maskOf(k) {
    const c = canvas(W, H), g = c.getContext('2d'), im = g.createImageData(W, H), out = new Uint32Array(im.data.buffer), { key } = this.paper.map
    for (let i = 0; i < key.length; i++) if (key[i] === k) out[i] = 0xffffffff
    g.putImageData(im, 0, 0)
    return c
  }
  move(e) { if (this.stroke) this.line(...this.at(e)) }
  line(x, y) {
    const s = this.scratch ||= canvas(W, H), g = s.getContext('2d')
    g.globalCompositeOperation = 'source-over'
    g.clearRect(0, 0, W, H)
    g.strokeStyle = this.color
    g.lineWidth = this.size
    g.lineCap = 'round'
    g.beginPath()
    g.moveTo(...this.stroke)
    g.lineTo(x, y + 0.01)
    g.stroke()
    g.globalCompositeOperation = 'destination-in'
    g.drawImage(this.mask.c, 0, 0)
    const b = this.paper.brushLayer().getContext('2d')
    b.globalCompositeOperation = this.tool === 'erase' ? 'destination-out' : 'source-over'
    b.drawImage(s, 0, 0)
    b.globalCompositeOperation = 'source-over'
    this.stroke = [x, y]
    this.draw()
  }

  undo() { const s = this.history.pop(); if (s) this.restore(s) }
  clear() { this.remember(); this.paper.clear(); this.draw() }
  close() {
    $.hidden = true
    this.paper.fillLayer()
    this.paper.map = null // 色块图一张 7 MB，用完就扔
    this.mask = null
  }
  done() { const p = this.paper; this.close(); this.onDone(p.id) }
  cancel() { this.restore(this.start); const p = this.paper; this.close(); this.onCancel?.(p.id) }
}
