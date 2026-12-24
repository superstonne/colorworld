// 动物行为和镜头的所有参数。照着 App 移植，数字必须和 Swift 一致：
//   ios/ColorWorld/World/Actor.swift、Nav.swift、World3D.swift、Toon.metal
// 在试玩版里调出更好的数字后，要把同一个数字改回 Swift（注释里写了对应的位置）。

export const FPS = 24
/** 模拟固定步长。App 按屏幕刷新走，这里固定，同一个种子每次结果一样。 */
export const DT = 1 / 60

export const RULES = {
  // Actor.usualSpeed：manifest 没写 speed 时用（米/秒）
  speed: { fly: 0.9, swim: 0.6, float: 0.25, hop: 0.55, walk: 0.45 },
  // Actor.init：身体半径 = 最长水平边 × scale，限制在 min–max；家门口窄时最多缩到 squeeze 倍
  body: { scale: 0.4, min: 0.08, max: 0.35, squeeze: 0.6 },
  // Actor.turnRate：每秒最多转多少弧度
  turn: { air: 3.5, float: 1.4, water: 2.4, land: 3, settle: 0.7, stepping: 1.2, greet: 7 },
  // Geo.pace：身子和去的方向差得太多就先原地转
  paceStop: 0.35,
  // Actor.advance（走路的）：起步 start 秒内逐渐加到全速，和动作过渡同步；到站前 stop 秒开始放慢，不低于 slow 倍；
  // 走路动作的快慢跟着实际速度，原地转身时也不低于 turning 倍
  gait: { start: 0.25, stop: 0.3, slow: 0.3, turning: 0.6 },
  // Actor.hopFactor：跳着走的只在腾空时前进（占一轮动作的比例）
  hop: { from: 0.2, to: 0.74 },
  // TripPlanner.trip
  trip: { wish: [1, 6], tries: 24, routes: 4 },
  // Actor.arrive / setOut / wake
  rest: { arrive: [2, 5], wake: [0.8, 3], wakeAir: 0.3, crowded: [1, 2.5], gaveUp: [0.5, 2] },
  homeEvery: 4,
  lookAround: 0.4,
  extraIdle: 0.5,
  // Actor.advance：被挡住 idle 秒后待机，reroute 秒后绕路；绕了 yields 次还不行就换目的地。
  // 一步也走不了超过 trapped 秒（真的被困死）才在 squeeze 秒里挤过去。gap：两只身体之间至少留多少米
  blocked: { idle: 0.25, reroute: 0.5, yields: 2, trapped: 15, squeeze: 2.5, gap: 0.03 },
  // Actor.cheer：飞着时被点到，先扇着翅膀转向镜头回应这么多秒，再飞回落脚点开心
  salute: 0.9,
  // Actor.overOthers：飞的离别的动物多近时从它头顶上过、留多高
  over: { near: 0.9, above: 0.12 },
  // Actor.leap：青蛙在落脚点之间跳，比动作里的跳再高多少米
  leap: 0.1,
  // Actor.setOut：飞的
  fly: { points: [1, 2], rise: [0.1, 0.45], ring: 0.3, drift: 0.3, most: 6 },
  // Flight：降落要多远、升降多快、没爬到高度时前进多慢
  flight: { run: 1.3, runMin: 0.2, climb: 0.9, ease: 3, slowest: 0.12, drag: 0.75, low: 0.5 },
  // Actor.fidget：睡着时隔几秒蹦一下
  twitch: { first: [2, 6], every: [4, 8] },
  blend: { normal: 0.25, sleep: 0.6, happy: 0.15 },
  // World3D：镜头
  camera: { fov: 40, near: 1.2, far: 26, nearPitch: -0.3, above: 0.3, reach: 7, heights: [0.05, 5.5], pitches: [-1.309, -0.14], back: 0.6 },
  // 上面 reach 起是 CameraRules：看着的地方离岛中心最远多少米、高度范围、俯角范围（弧度）；back 是退出画板后飞回去的时间
  // CameraField：镜头离表面至少 margin 米，离动物至少 bodyMargin 米；origin、size 是地图的范围（米）
  field: { cell: 0.1, origin: [-7.5, -1, -7.5], size: [15, 7, 15], margin: 0.18, bodyMargin: 0.15, step: 0.06, slide: 0.9, arches: [0, 0.8, 1.6, 2.6, 4, 6, 9, 14], drift: 1.5 },
  // Hand：手里拿着整个小世界（hand.js）。距离都用「现在的距离 ÷ 全景的距离」来说
  hand: {
    whole: [0.45, 0.8],     // 比 0.8 远：拖动是转；比 0.45 近：拖动是挪；中间慢慢过渡
    centre: [0.5, 1],       // 从 0.5 往外缩，世界慢慢回到画面正中
    reach: 6,               // 凑近时最远能看到离岛中心几米的地方
    turn: 3.0,              // 手指划过整个屏幕宽，世界转多少弧度
    tilt: 1.1, tiltMost: 0.45, // 手指划过整个屏幕高，俯角变多少；最多偏多少
    memory: 0.06, friction: 3.4, spinMost: 3.5, slideMost: 1.6, // 松手后滑多久、最快多快
    upright: 4, spring: 9,  // 俯角摆正、缩过头弹回来有多快
    gather: 5,              // 往外缩时，世界回到正中有多快
    over: 0.12,             // 最多缩过头多少
    slack: 0.6, backs: [1, 1.35, 1.8, 2.4], rise: 12, fall: 2.2, push: 16, touch: 0.1, quick: 2.2, ahead: [0, 0.15, 0.3, 0.45], // 被挡住时抬高、退后，抬得快、落得慢；每秒最多抬多少；提前看几秒
  },
  // World3D.pick：点在动物附近多少点以内算点中；手指偏了时，离边多少点以内的东西也算（天空上宽松，草地上只算小东西）
  pick: { near: 44, nearSmall: 24, smallThing: 1.2, sky: 40, ground: 22 },
  // Toon.metal
  toon: { light: [-0.45, 0.82, 0.55], dark: [0.76, 0.78, 0.86], edge: 0.13, edgePower: 2.2, line: 0.0029 },
}

/** 固定种子的随机数（mulberry32）。 */
export class Rng {
  constructor(seed) { this.s = seed >>> 0 }
  next() {
    this.s = (this.s + 0x6d2b79f5) >>> 0
    let t = this.s
    t = Math.imul(t ^ (t >>> 15), t | 1)
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61)
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296
  }
  range(a, b) { return a + (b - a) * this.next() }
  int(a, b) { return a + Math.floor(this.next() * (b - a + 1)) }
  pick(list) { return list[Math.floor(this.next() * list.length)] }
}
