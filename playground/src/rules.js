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
  // Actor.mood：没涂色的（calm）也在过日子，只是慢一点、近一点、歇得久一点；涂好的（happy）跑得远、歇得短、常常开心一跳。
  // pace：速度和动作一起乘多少；trip：一次想走多少米；longest：一次最多走几秒（小猫走得慢，别一走就是一分钟）；range：离家多少米以内（涂好的满岛跑）；rest：到站歇几秒；
  // extra：歇着时换小动作的机会；hop：到站后开心一跳的机会；joy：走着走着隔几秒开心一跳；points：会飞的一次绕几个点
  mood: {
    // 走得慢的（小猫每秒 0.15 米）在全景里看着像没动：脚步和速度一起加快，最多 most 倍，加到每秒 brisk 米为止
    zip: { brisk: 0.36, most: 1.7 },
    calm: { pace: 0.75, trip: [0.7, 2.2], longest: 12, range: 2.4, rest: [2.5, 6.5], extra: 0.75, hop: 0, points: [1, 2] },
    happy: { pace: 1.15, trip: [2.5, 7], longest: 16, range: 99, rest: [1.2, 3.5], extra: 0.6, hop: 0.45, joy: [8, 18], points: [2, 4] },
  },
  // Actor.trait：每只的脾气，从名字算出来，每次都一样。tempo：快慢；patience：歇多久；curious：多爱招呼孩子；sleepy：多爱打盹
  trait: { tempo: [0.92, 1.08], patience: [0.75, 1.3], curious: [0.75, 1.3], sleepy: [0.5, 1.5] },
  // Actor.wander：挑目的地试几个点、最多算几条路；离家超出 range 的每米扣几分
  wander: { tries: 40, routes: 4, far: 2 },
  // Actor.pause：没涂色的歇下来时打个盹的机会、睡几秒、同时最多几只、醒着满几秒才会困
  nap: { chance: 0.2, last: [9, 17], most: 2, after: 10 },
  // Actor.meet：两只涂好的碰面。chance：出门时去找伙伴的机会；far：多远以内的；every：隔几秒才再碰面；
  // room：面对面时比「刚好不碰」再多留几米；wait：最多等几秒；look：走到多近时等着的那只转过去看
  meet: { chance: 0.5, far: 6, every: [15, 30], room: 0.08, wait: 22, look: 2.5 },
  // Actor.awaitTurn：刚打开世界时大家在 spread 秒里一只接一只动起来，前 head 秒的那些一开始就在走
  opening: { spread: 5, head: 1 },
  // Actor.cheer：没涂色的被点到，回应完在原地等孩子这么多秒，好让画板对准它
  stay: 8,
  // Actor.setOut / wake
  rest: { wake: [0.8, 3], wakeAir: 0.3, crowded: [1, 2.5], gaveUp: [0.5, 2], napped: [0.8, 2], met: [0.6, 3] },
  homeEvery: 4,
  lookAround: 0.4,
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
  // Actor.beckon：没涂色的隔几秒转过来招呼一下孩子「给我涂颜色」；一次只有一只，两次之间至少隔 gap 秒；hop：用开心一跳来招呼的机会
  twitch: { first: [4, 16], every: [18, 34], gap: 4, hop: 0.5 },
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
  toon: { light: [-0.45, 0.82, 0.55], dark: [0.76, 0.78, 0.86], edge: 0.13, edgePower: 2.2, line: 0.0026,
    ink: [0.2, 0.18, 0.24], softInk: [0.5, 0.5, 0.58], softLine: 0.0015, quietInk: 0.66 },
  // 还没涂的背景是什么灰（sRGB）。主角不在这里，保持纯白
  tones: {
    sky: [0.95, 0.93, 0.98], cloud: [0.95, 0.95, 0.99], cloud_base: [0.88, 0.89, 0.96], rest: [0.9, 0.91, 0.97], mountain: [0.8, 0.82, 0.91],
    grass: [0.84, 0.86, 0.91], sand: [0.88, 0.88, 0.93], path: [0.93, 0.93, 0.96], river: [0.71, 0.78, 0.89], pond: [0.71, 0.78, 0.89], lily: [0.8, 0.84, 0.89],
    tree: [0.74, 0.77, 0.84], apple: [0.76, 0.79, 0.86], orange: [0.76, 0.79, 0.86], banana: [0.76, 0.79, 0.86], tuft: [0.73, 0.76, 0.83],
    flower: [0.86, 0.86, 0.92], sun: [0.92, 0.92, 0.95], moon: [0.92, 0.92, 0.95], star: [0.92, 0.92, 0.95], other: [0.85, 0.86, 0.93],
  },
  // 天空只褪掉这么多颜色，留一点淡淡的蓝，不阴沉
  skyQuiet: 0.62,
  // 没涂的主角身后的柔光：是身体的几倍大、在画面上至少多大（点）、多亮、多久呼吸一次（秒）
  glow: { scale: 2, least: 96, alpha: 0.9, pulse: 2.6, lift: 0.03, color: [1, 0.94, 0.66], others: 0.3 },
  // Relay：涂好一个带出下一个（relay.js）。reach：颜色散开几米；speed：每秒散多远；soak：一滴晕开几秒；drops：几滴；
  // orb：光点每秒飞几米；wait：下一个原地等多久；visit：多近的动物会自己走过来；haste：带路时最多快几倍，trek：想在几秒里走到；
  // chapter：涂好几个就歇一口气，看看整个世界；breath：歇几秒才请下一个；linger：有故事的两个（兔子和花）近看几秒再退远；
  // nudge：隔几秒招呼一次；hint：孩子几秒没动就伸出小手；late：请来的动物最多等几秒；enter：它从几米外进画面；
  // tint：没涂的东西染上几成颜色，pale：颜色兑多少白，low：离地这么高（米）就慢慢染不上了，树和房子只染到根
  relay: { reach: 2.4, speed: 2.6, soak: 0.8, drops: 22, sparks: 110, orb: 3, wait: 14, visit: 4, haste: 3, trek: 3, nudge: 8, hint: 9, chapter: 4, breath: 11, linger: 3.4, late: 2.1, enter: 3, tint: 0.62, pale: 0.4, low: [0.25, 1.3] },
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
