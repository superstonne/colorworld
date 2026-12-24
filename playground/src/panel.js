// 右边的调试面板。
const $ = document.getElementById('panel')

const STORY = { bridge: '排队过桥', water: '玩水', nap: '树下打盹', hello: '互相问好' }

export class Panel {
  constructor(app, { reload }) {
    this.app = app
    const w = app.world
    const option = d => `<option value="${d.dir}"${d.dir === app.dir ? ' selected' : ''}>${d.name} ${d.version}${d.actorsFrom ? '（新动物）' : ''}</option>`
    $.innerHTML = `<h1>ColorWorld 试玩</h1>
      <select data-k="world" aria-label="世界和版本">${app.index.map(option).join('')}</select>
      <small data-t="when"></small>
      <h2>涂色</h2><div class="row"><button data-do="paintAll">全部涂好</button><button data-do="clearAll">全部变回黑白</button></div>
      <h2>时间</h2><div class="row"><button data-do="pause">暂停</button><button data-do="step">走一步</button><button data-do="step10">走 10 步</button></div>
      <div class="row">倍速 <input data-k="rate" type="range" min="0" max="5" step="1" value="2" aria-label="倍速"><span data-t="rate"></span></div>
      <div class="row">种子 <input data-k="seed" type="number" value="${app.seed}" aria-label="随机种子"><button data-do="restart">从头再来</button></div>
      <h2>显示</h2>
      <div class="row"><label><input type="checkbox" data-show="nav"${w.nav ? '' : ' disabled'}>能走的地图</label><label><input type="checkbox" data-show="routes">路线和身体</label></div>
      <div class="row"><label><input type="checkbox" data-show="states">动物状态</label><label><input type="checkbox" data-show="ruler">尺寸标尺</label></div>
      ${w.nav ? '' : '<small>这个版本没有能走的地图，动物只在自己的活动圈里走。</small>'}
      ${w.door ? '<div class="row"><label><input type="checkbox" data-k="door">守护者之门</label></div>' : ''}
      ${w.stories ? `<h2>小故事（涂好的动物自己演）</h2><div class="row">${w.stories.kinds.map(k => `<button data-story="${k}">${STORY[k] ?? k}</button>`).join('')}</div>` : ''}
      <h2>镜头</h2><div class="row"><button data-do="far">回到全景</button></div>
      <h2>动物（点名字跳到跟前）</h2><table>${Object.keys(w.actors).map(id => `<tr><td><button data-visit="${id}">${w.element(id).name}</button></td><td data-s="${id}"></td></tr>`).join('')}</table>
      <h2>怎么玩</h2><small>拖动：转整个世界，凑近后是挪着看。滚轮或双指：放大缩小，缩到头就是完整的岛。左下角小房子：回到正面。右下角的云：涂天空。点黑白的东西开始涂色，点涂好的动物跟它打招呼。</small>
      <small data-t="fps"></small>`
    const RATES = [0.1, 0.5, 1, 2, 4, 8]
    this.text('rate', '1×')
    const d = app.index.find(x => x.dir === app.dir)
    if (d) this.text('when', `模型转换于 ${new Date(d.converted).toLocaleString('zh-CN')}`)
    const actions = {
      paintAll: async b => { b.disabled = true; b.textContent = '正在涂…'; await w.paintAll(app.seed); b.disabled = false; b.textContent = '全部涂好' },
      clearAll: () => { w.clearAll(); document.getElementById('tip').hidden = true },
      pause: b => { app.paused = !app.paused; b.textContent = app.paused ? '继续' : '暂停'; b.classList.toggle('on', app.paused) },
      step: () => { this.hold(); app.step(1) },
      step10: () => { this.hold(); app.step(10) },
      restart: () => { app.seed = Math.abs(Math.trunc(+$.querySelector('[data-k=seed]').value)) || 0; w.restart(app.seed) },
      far: () => w.wholeWorld(),
    }
    $.onclick = e => {
      const b = e.target, { do: act, visit, story } = b.dataset
      if (act) actions[act](b)
      if (visit) w.visit(visit)
      if (story && !w.stories.start(story)) { b.textContent = '再等等'; setTimeout(() => { b.textContent = STORY[story] ?? story }, 1200) }
      this.refresh()
    }
    $.oninput = e => {
      const { k, show } = e.target.dataset
      if (show) app.overlay.show[show] = e.target.checked
      if (k === 'rate') { app.rate = RATES[e.target.value]; this.text('rate', `${app.rate}×`) }
      if (k === 'door') w.door.visible = e.target.checked
      if (k === 'world') reload({ world: e.target.value })
    }
    this.refresh()
  }

  hold() { if (!this.app.paused) $.querySelector('[data-do=pause]').click() }
  text(k, s) { $.querySelector(`[data-t=${k}]`).textContent = s }
  refresh() {
    for (const [id, a] of Object.entries(this.app.world.actors)) {
      const td = $.querySelector(`[data-s="${id}"]`)
      if (td.textContent !== a.state) td.textContent = a.state
    }
    if (this.app.fps) this.text('fps', `每秒 ${this.app.fps} 帧`)
  }
}
