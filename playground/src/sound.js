// 几个轻轻的铃声，用浏览器现场合成，没有声音文件。
let ctx = null
const SCALE = [523.25, 587.33, 659.25, 783.99, 880, 1046.5, 1174.66, 1318.5]

/** 浏览器要等孩子碰过屏幕才准出声。 */
export function unlock() {
  ctx ||= window.AudioContext ? new AudioContext() : null
  if (ctx?.state === 'suspended') ctx.resume()
}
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
