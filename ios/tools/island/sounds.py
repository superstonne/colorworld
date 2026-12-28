"""小岛的音效：放下、盖屋顶、敲碎、转方向、摆东西。全部用算式合成，没有用别人的录音，可以商用。
用法：python ios/tools/island/sounds.py（要 numpy 和 ffmpeg），写到 ios/ColorWorld/Resources/sounds/island-*.m4a。"""
import subprocess
import tempfile
import wave
from pathlib import Path

import numpy as np

RATE = 44100
OUT = Path(__file__).resolve().parents[2] / "ColorWorld" / "Resources" / "sounds"
dice = np.random.default_rng(7)


def empty(seconds):
    return np.zeros(int(RATE * seconds))


def add(track, sound, at, volume=1.0):
    i = int(RATE * at)
    n = min(len(sound), len(track) - i)
    track[i:i + n] += sound[:n] * volume


def noise(seconds, low, high, fade):
    """一小段沙沙声，只留 low–high 赫兹。"""
    n = int(RATE * seconds)
    waves = np.fft.rfft(dice.standard_normal(n))
    f = np.fft.rfftfreq(n, 1 / RATE)
    waves *= np.exp(-((np.log(np.maximum(f, 1)) - np.log((low * high) ** 0.5)) / (np.log(high / low) / 2)) ** 2)
    s = np.fft.irfft(waves, n)
    return s / np.abs(s).max() * np.exp(-np.arange(n) / RATE / fade)


def knock(pitch, seconds=0.3):
    """敲木头：几个不成倍数的音，高的先没；加一点碰到的脆响和落下的闷响。"""
    t = np.arange(int(RATE * seconds)) / RATE
    s = sum(v * np.sin(2 * np.pi * pitch * k * t) * np.exp(-t / d) for k, v, d in [(1, 1, 0.055), (2.42, 0.45, 0.028), (4.1, 0.22, 0.014)])
    s += 0.7 * np.sin(2 * np.pi * (90 * t + 60 * 0.03 * (1 - np.exp(-t / 0.03)))) * np.exp(-t / 0.06)
    s += 0.35 * np.pad(noise(0.02, 2000, 7000, 0.004), (0, len(t) - int(RATE * 0.02)))
    return s * np.minimum(1, np.arange(len(t)) / 40)


def pop():
    """啵的一下：音往上跑。"""
    t = np.arange(int(RATE * 0.22)) / RATE
    f = 280 + 620 * (1 - np.exp(-t / 0.035))
    s = np.sin(2 * np.pi * np.cumsum(f) / RATE) * np.exp(-t / 0.05) * np.minimum(1, t / 0.003)
    return s + 0.25 * np.pad(noise(0.03, 900, 4000, 0.006), (0, len(t) - int(RATE * 0.03)))


def smash():
    """敲碎：一下重的，接着小块哗啦啦掉下来，越来越轻。"""
    s = empty(0.75)
    add(s, knock(210, 0.35), 0, 1.0)
    add(s, noise(0.3, 700, 5000, 0.05), 0, 0.9)
    at = 0.05
    for i in range(11):
        add(s, knock(dice.uniform(700, 1700), 0.12), at, 0.5 * 0.84 ** i)
        add(s, noise(0.05, 1500, 6000, 0.01), at, 0.35 * 0.84 ** i)
        at += dice.uniform(0.025, 0.06)
    return s


def turn():
    """转一格：呼的一下，咔嗒到位。"""
    s = empty(0.34)
    n = int(RATE * 0.17)
    add(s, noise(0.17, 500, 2600, 9) * np.sin(np.linspace(0, np.pi, n)) ** 2, 0, 0.45)
    add(s, knock(980, 0.14), 0.13, 0.9)
    return s


def roof():
    """一片片盖上去：一串往上走的敲木头。"""
    s = empty(0.75)
    for i, k in enumerate([1, 1.122, 1.26, 1.498, 1.682]):
        add(s, knock(520 * k), i * 0.075, 0.7 + 0.075 * i)
    return s


def save(name, s):
    s = np.concatenate([s * np.minimum(1, np.arange(len(s), 0, -1) / 400), np.zeros(int(RATE * 0.03))])
    s = np.tanh(s / np.abs(s).max() * 1.4)
    data = (s / np.abs(s).max() * 0.8 * 32767).astype("<i2")
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder) / "a.wav"
        with wave.open(str(path), "wb") as f:
            f.setnchannels(1)
            f.setsampwidth(2)
            f.setframerate(RATE)
            f.writeframes(data.tobytes())
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", str(path), "-c:a", "aac", "-b:a", "96k", "-map_metadata", "-1", "-fflags", "+bitexact", str(OUT / f"island-{name}.m4a")], check=True)
    print(name, f"{len(s) / RATE:.2f} 秒", "响度", round(float(np.sqrt(np.mean((data / 32767.0) ** 2))), 3))


if __name__ == "__main__":
    # 越高的一层声音越高，盖楼时一层层往上走
    for i, pitch in enumerate([440, 523, 622, 740]):
        save(f"put{i + 1}", knock(pitch))
    save("roof", roof())
    save("break", smash())
    save("turn", turn())
    save("pop", pop())
