// 提前算好的光：盖住岛的哪一块、切成多少格、怎么铺在一张图里。和 ios/ColorWorld/World/LightVolume.swift、Toon.metal 一致。
export const VOLUME = {
  origin: [-7.5, -1, -7.5], size: [15, 7, 15], // 米
  res: [120, 56, 120], tiles: [8, 7],          // 56 层，8 列 7 行
}
