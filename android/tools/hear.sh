#!/bin/bash
# 把装在 App 里的听写下载到 android/app/hear（或者第一个参数给的文件夹）。都是官方发布页的，对过指纹才用。
# 程序 sherpa-onnx：Apache-2.0。模型 SenseVoiceSmall（FunAudioLLM，阿里）：FunASR 模型许可 1.1，要注明来源、保留名字，写在家长中心里。
set -euo pipefail
to=${1:-$(dirname "$0")/../app/hear}; mkdir -p "$to/assets/hear"; cd "$to"
from=https://github.com/k2-fsa/sherpa-onnx/releases/download
name=sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2024-07-17
curl -fsSL -o sherpa-onnx.aar $from/v2.0.4/sherpa-onnx-static-link-onnxruntime-2.0.4.aar
curl -fsSL -o model.tar.bz2 $from/asr-models/$name.tar.bz2
echo "0a8a733aeec4da28f0a22375606ee1c7d8b9c7125babd707a9a0d4e3a3975087  sherpa-onnx.aar
7d1efa2138a65b0b488df37f8b89e3d91a60676e416f515b952358d83dfd347e  model.tar.bz2" | sha256sum -c
tar xjf model.tar.bz2 $name/model.int8.onnx $name/tokens.txt
mv $name/model.int8.onnx $name/tokens.txt assets/hear/
rm -r model.tar.bz2 $name
