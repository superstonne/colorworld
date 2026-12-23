"""把云端录的 `-demo child` 试玩录像做成验收视频：配上 App 说的话（Windows 系统朗读）、下方字幕、上方居中的步骤小标题。

用法（在 Windows 本机，需要 ffmpeg）：
    python ios/tools/acceptance.py <child.mp4> <child-log.json> <rec-start.txt> <输出.mp4>

child-log.json 是 App 在演示模式里写的事件记录（见 App.swift 的 DemoLog）：
    [{"at": 1766400000.12, "kind": "say", "text": "A pink rabbit!", "zh": "一只粉色的兔子！"},
     {"at": ..., "kind": "step", "text": "唤醒仪式"}, {"at": ..., "kind": "sound", "text": "right"}]
rec-start.txt 是录屏开始时的 Unix 时间（秒），两者相减就是事件在视频里的时间。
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


def main(video: str, log: str, start: str, output: str) -> None:
    events = json.loads(Path(log).read_text(encoding="utf-8"))
    t0 = float(Path(start).read_text().strip())
    tmp = Path(tempfile.mkdtemp(prefix="acceptance-"))

    # 字幕：步骤小标题在左上，App 说的话在下方（英文 + 中文意思）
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
        a = e["at"] - t0
        b = steps[i + 1]["at"] - t0 if i + 1 < len(steps) else a + 3600
        ass.append(f"Dialogue: 0,{ts(a)},{ts(b)},Step,{e['text']}")
    voices = []
    for k, e in enumerate(x for x in events if x["kind"] == "say"):
        a = e["at"] - t0
        line = e["text"] + (r"\N" + e["zh"] if e.get("zh") else "")
        ass.append(f"Dialogue: 0,{ts(a)},{ts(a + 3.2)},Say,{line}")
        wav = tmp / f"say{k}.wav"
        speak(e["text"], wav)
        voices.append((a, wav))
    for k, e in enumerate(x for x in events if x["kind"] == "sound" and x["text"] in TONES):
        wav = tmp / f"{e['text']}.wav"
        if not wav.exists():
            tone_wav(e["text"], wav)
        voices.append((e["at"] - t0, wav))
    sub = tmp / "subs.ass"
    sub.write_text("\n".join(ass), encoding="utf-8-sig")

    # 每句朗读按时间延迟后混在一起
    cmd = ["ffmpeg", "-v", "error", "-y", "-i", video]
    for _, wav in voices:
        cmd += ["-i", str(wav)]
    sub_path = str(sub).replace("\\", "/").replace(":", r"\:")
    filters = [f"[0:v]{CROP},subtitles='{sub_path}'[v]"]
    if voices:
        for i, (a, _) in enumerate(voices, start=1):
            filters.append(f"[{i}:a]adelay={int(a * 1000)}:all=1[a{i}]")
        filters.append("".join(f"[a{i}]" for i in range(1, len(voices) + 1))
                       + f"amix=inputs={len(voices)}:normalize=0[a]")
        cmd += ["-filter_complex", ";".join(filters), "-map", "[v]", "-map", "[a]", "-c:a", "aac", "-b:a", "128k"]
    else:
        cmd += ["-filter_complex", filters[0], "-map", "[v]"]
    cmd += ["-c:v", "libx264", "-crf", "21", "-pix_fmt", "yuv420p", "-movflags", "+faststart", output]
    subprocess.run(cmd, check=True)
    print("done:", output, f"steps={len(steps)} audio={len(voices)}")


if __name__ == "__main__":
    if len(sys.argv) != 5:
        sys.exit(__doc__)
    main(*sys.argv[1:])
