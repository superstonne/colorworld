"""把云端录的 `-demo child` 试玩录像做成验收视频：配上 App 说的话（Windows 系统朗读）、下方字幕、上方居中的步骤小标题。

用法（在 Windows 本机，需要 ffmpeg）：
    python ios/tools/acceptance.py <child.mp4> <child-log.json> <rec-start.txt> <输出.mp4>

child-log.json 是 App 在演示模式里写的事件记录（见 App.swift 的 DemoLog）：
    [{"at": 1766400000.12, "kind": "say", "text": "A pink rabbit!", "zh": "一只粉色的兔子！"},
     {"at": ..., "kind": "step", "text": "唤醒仪式"}, {"at": ..., "kind": "sound", "text": "right"}]
rec-start.txt 是录屏开始时的 Unix 时间（秒）。录屏实际开始得晚几秒，所以 App 开头和结尾各在左上角闪一下品红方块
（事件 kind=sync），这里在录像里找到方块，按它对齐配音和字幕；成片剪掉方块和前后的空等。没有方块时按 rec-start 估。
录像是竖着的 iPad 画面加黑边：先裁成横屏 1280 宽。
"""
import json
import math
import struct
import subprocess
import wave
import sys
import tempfile
from pathlib import Path

CROP = "crop=1640:1140:0:610,scale=1280:-2"


def ts(sec: float) -> str:
    h, rem = divmod(max(sec, 0), 3600)
    m, s = divmod(rem, 60)
    return f"{int(h)}:{int(m):02d}:{s:05.2f}"


def speak(text: str, out: Path) -> None:
    """Windows 自带的朗读（英文用英文声音，中文颜色名用中文声音），和 iPad 上的系统朗读接近。"""
    culture = "zh-*" if any("一" <= ch <= "鿿" for ch in text) else "en-*"
    ps = (
        "Add-Type -AssemblyName System.Speech;"
        "$s = New-Object System.Speech.Synthesis.SpeechSynthesizer;"
        f"$v = $s.GetInstalledVoices() | Where-Object {{ $_.VoiceInfo.Culture.Name -like '{culture}' }} | Select-Object -First 1;"
        "if ($v) { $s.SelectVoice($v.VoiceInfo.Name) };"
        "$s.Rate = -2;"
        f"$s.SetOutputToWaveFile('{out}');"
        f"$s.Speak('{text.replace(chr(39), chr(39) * 2)}');"
        "$s.Dispose()"
    )
    subprocess.run(["powershell", "-NoProfile", "-Command", ps], check=True)


# App 里的提示音（Sound.swift 用代码合成），这里按同样的音高合成出来
TONES = {
    "tick": [(0.0, 880, 0.1, 0.1)],
    "right": [(i * 0.085, f, 0.32, 0.18) for i, f in enumerate([784, 1047, 1319, 1568])],
    "wrong": [(0.0, 300, 0.2, 0.24), (0.2, 225, 0.3, 0.24)],
    "fanfare": [(i * 0.12, f, 0.22, 0.18) for i, f in enumerate([523, 659, 784, 1047])],
}


def tone_wav(name: str, out: Path) -> None:
    rate = 44100
    notes = TONES[name]
    length = max(t + d for t, _, d, _ in notes)
    samples = [0.0] * int(length * rate + 1)
    for start, f, dur, vol in notes:
        n = int(dur * rate)
        for i in range(n):
            t = i / n
            samples[int(start * rate) + i] += math.sin(2 * math.pi * f * i / rate) * vol * min(1, i / 120) * 0.005 ** t
    with wave.open(str(out), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes(b"".join(struct.pack("<h", int(max(-1, min(1, x)) * 32000)) for x in samples))


def find_sync(video: str) -> list[float]:
    """录像里左上角品红方块出现的时间（秒），每闪一次记一个。录屏开始得比记下的时间晚几秒，靠它对齐。"""
    # 竖着的录屏里横屏画面从 y=610 开始，方块（24pt，约 33 像素）在画面左上角
    fps = 10
    out = subprocess.run(["ffmpeg", "-v", "error", "-i", video, "-vf", f"fps={fps},crop=16:16:6:616,scale=4:4",
                          "-f", "rawvideo", "-pix_fmt", "rgb24", "-"], check=True, capture_output=True).stdout
    size = 4 * 4 * 3
    hits, last = [], -10.0
    for i in range(len(out) // size):
        px = out[i * size:(i + 1) * size]
        r, g, b = (sum(px[k::3]) / 16 for k in range(3))
        t = i / fps
        if r > 200 and g < 90 and b > 200:
            if t - last > 1.0:
                hits.append(t)
            last = t
    return hits


def main(video: str, log: str, start: str, output: str) -> None:
    events = json.loads(Path(log).read_text(encoding="utf-8"))
    rec = float(Path(start).read_text().strip())
    syncs = [e["at"] for e in events if e["kind"] == "sync"]
    events = [e for e in events if e["kind"] != "sync"]
    marks = find_sync(video) if syncs else []
    # 事件时间 → 录像里的时间。有两个对时点就按两点连线（顺便校正录屏的快慢），一个就只平移
    if len(marks) >= 2 and len(syncs) >= 2:
        a1, a2, v1, v2 = syncs[0], syncs[-1], marks[0], marks[-1]
        vt = lambda t: v1 + (t - a1) * (v2 - v1) / (a2 - a1)
    elif marks and syncs:
        vt = lambda t: marks[0] + (t - syncs[0])
    else:
        vt = lambda t: t - rec
    if syncs:
        print("sync marks in video:", [round(m, 2) for m in marks], "delay:", round(vt(syncs[0]) - (syncs[0] - rec), 2))
    # 剪掉前面的启动和最后的静止画面：第一步前 0.5 秒到最后一步后 0.8 秒；中间闪过的对时方块用 delogo 抹掉
    cut = max(vt(min(e["at"] for e in events)) - 0.5, 0)
    length = vt(max(e["at"] for e in events)) + 0.8 - cut
    tmp = Path(tempfile.mkdtemp(prefix="acceptance-"))

    def at(e: dict) -> float:
        return vt(e["at"]) - cut

    # 字幕：步骤小标题在上方，App 说的话在下方（英文 + 中文意思）；下一句来了上一句就收起，不叠在一起
    ass = [
        "[Script Info]", "ScriptType: v4.00+", "PlayResX: 1280", "PlayResY: 890", "",
        "[V4+ Styles]",
        "Format: Name, Fontname, Fontsize, PrimaryColour, OutlineColour, BackColour, Bold, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV",
        "Style: Step,Microsoft YaHei,30,&H00FFFFFF,&H00000000,&H80000000,1,3,2,0,8,30,30,24",
        "Style: Say,Microsoft YaHei,36,&H00FFFFFF,&H00000000,&H80000000,1,3,2,0,2,40,40,40",
        "", "[Events]", "Format: Layer, Start, End, Style, Text",
    ]
    steps = [e for e in events if e["kind"] == "step"]
    for i, e in enumerate(steps):
        a = at(e)
        b = at(steps[i + 1]) if i + 1 < len(steps) else length
        ass.append(f"Dialogue: 0,{ts(a)},{ts(b)},Step,{e['text']}")
    voices = []
    says = [e for e in events if e["kind"] == "say"]
    for k, e in enumerate(says):
        a = at(e)
        b = min(a + 3.0, at(says[k + 1])) if k + 1 < len(says) else a + 3.0
        line = e["text"] + (r"\N" + e["zh"] if e.get("zh") else "")
        ass.append(f"Dialogue: 0,{ts(a)},{ts(b)},Say,{line}")
        wav = tmp / f"say{k}.wav"
        speak(e["text"], wav)
        voices.append((a, wav))
    for e in (x for x in events if x["kind"] == "sound" and x["text"] in TONES):
        wav = tmp / f"{e['text']}.wav"
        if not wav.exists():
            tone_wav(e["text"], wav)
        voices.append((at(e), wav))
    voices = [(a, w) for a, w in voices if 0 <= a < length]
    sub = tmp / "subs.ass"
    sub.write_text("\n".join(ass), encoding="utf-8-sig")

    # 每句朗读按时间延迟后混在一起
    cmd = ["ffmpeg", "-v", "error", "-y", "-ss", f"{cut:.3f}", "-t", f"{length:.3f}", "-i", video]
    for _, wav in voices:
        cmd += ["-i", str(wav)]
    sub_path = str(sub).replace("\\", "/").replace(":", r"\:")
    erase = "".join(f",delogo=x=1:y=1:w=40:h=40:enable='between(t,{m - cut - 0.3:.2f},{m - cut + 1.0:.2f})'" for m in marks)
    filters = [f"[0:v]{CROP}{erase},subtitles='{sub_path}'[v]"]
    if voices:
        for i, (a, _) in enumerate(voices, start=1):
            filters.append(f"[{i}:a]adelay={int(a * 1000)}:all=1[a{i}]")
        filters.append("".join(f"[a{i}]" for i in range(1, len(voices) + 1))
                       + f"amix=inputs={len(voices)}:normalize=0[a]")
        cmd += ["-filter_complex", ";".join(filters), "-map", "[v]", "-map", "[a]", "-c:a", "aac", "-b:a", "128k"]
    else:
        cmd += ["-filter_complex", filters[0], "-map", "[v]"]
    cmd += ["-t", f"{length:.3f}", "-c:v", "libx264", "-crf", "21", "-pix_fmt", "yuv420p", "-movflags", "+faststart", output]
    subprocess.run(cmd, check=True)
    print("done:", output, f"steps={len(steps)} audio={len(voices)}")


if __name__ == "__main__":
    if len(sys.argv) != 5:
        sys.exit(__doc__)
    main(*sys.argv[1:])
