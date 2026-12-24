// 声音：public/sounds 里的文件（ChatGPT 生成），加上几个现场合成的铃声。文件没有或还没读完时就不响，不影响玩。
let ctx = null, music = null
const files = {}
const NAMES = ['awaken', 'spread', 'rabbit', 'butterfly', 'cat', 'dog', 'bird', 'duck', 'frog', 'fish', 'forest-music']
const MUSIC = 0.16 // 背景音乐要很轻，不盖过别的
const SCALE = [523.25, 587.33, 659.25, 783.99, 880, 1046.5, 1174.66, 1318.5]

/** 浏览器要等孩子碰过屏幕才准出声。 */
export function unlock() {
  ctx ||= window.AudioContext ? new AudioContext() : null
  if (ctx?.state === 'suspended') ctx.resume()
  if (!ctx || files.asked) return
  files.asked = true
  for (const n of NAMES) fetch(`/sounds/${n}.m4a`).then(r => r.ok && /audio|mp4/.test(r.headers.get('content-type')) ? r.arrayBuffer() : null)
    .then(b => b && ctx.decodeAudioData(b)).then(b => { if (b) { files[n] = b; if (n === 'forest-music') playMusic() } }).catch(e => console.warn('声音没读到', n, e))
}
/** 放一个声音；没有这个文件时返回 false。 */
export function play(name, volume = 0.6, delay = 0) {
  if (!files[name] || ctx?.state !== 'running') return false
  const s = ctx.createBufferSource(), g = ctx.createGain()
  s.buffer = files[name]
  g.gain.value = volume
  s.connect(g).connect(ctx.destination)
  s.start(ctx.currentTime + delay)
  duck(delay + s.buffer.duration)
  return true
}
function playMusic() {
  const s = ctx.createBufferSource()
  music = ctx.createGain()
  music.gain.setValueAtTime(0, ctx.currentTime)
  music.gain.linearRampToValueAtTime(MUSIC, ctx.currentTime + 3)
  s.buffer = files['forest-music']
  s.loop = true
  s.connect(music).connect(ctx.destination)
  s.start()
}
/** 别的声音响时，音乐先让一让。 */
function duck(seconds) {
  if (!music) return
  const t = ctx.currentTime
  music.gain.cancelScheduledValues(t)
  music.gain.setTargetAtTime(MUSIC * 0.4, t, 0.1)
  music.gain.setTargetAtTime(MUSIC, t + seconds, 0.6)
}
/** iPad 上手指抬起才算「碰过」，按下不算；在哪碰都行，画板上也行。 */
for (const e of ['pointerup', 'touchend', 'click']) document.addEventListener(e, unlock, true)
/** 切到别的 App 时安静，回来接着响。 */
document.addEventListener('visibilitychange', () => { if (ctx) document.hidden ? ctx.suspend() : ctx.resume() })
/** 第 n 个音，delay 秒后响。五声音阶，怎么叠都不难听。 */
export function chime(n, delay = 0, volume = 0.12) {
  if (ctx?.state !== 'running') return
  const t = ctx.currentTime + delay, gain = ctx.createGain()
  gain.connect(ctx.destination)
  gain.gain.setValueAtTime(0, t)
  gain.gain.linearRampToValueAtTime(volume, t + 0.012)
  gain.gain.exponentialRampToValueAtTime(0.0001, t + 0.9)
  for (const [k, v] of [[1, 1], [2.01, 0.28]]) {
    const o = ctx.createOscillator(), g = ctx.createGain()
    o.frequency.value = SCALE[n % SCALE.length] * k
    g.gain.value = v
    o.connect(g).connect(gain)
    o.start(t)
    o.stop(t + 1)
  }
}
