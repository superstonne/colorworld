#!/bin/bash
# 在模拟器上走一遍「覆盖安装」：装旧版、真的画几样、打开彩虹王国，再把新版装上去，看画和世界在不在。
# 只在云端的 Mac 上跑：tools/upgrade-test.sh 旧版的提交号（在 ios 目录里，要有 UDID 和编好的 build-sim）
set -eo pipefail
OLD=$1; APP=com.colorworld.app; HERE=$PWD; OUT=$HERE/shots/upgrade; WORK=$RUNNER_TEMP/old-app
NEW=$HERE/build-sim/Build/Products/Release-iphonesimulator/ColorWorld.app
mkdir -p "$OUT"
git fetch --depth 1 origin "$OLD"
git worktree add --force --detach "$WORK" "$OLD"
cd "$WORK/ios"
# 旧版的演示把画放在临时文件夹。只改这一处，让它像孩子玩那样存进自己的文件夹，存的办法还是旧版的
sed -i '' 's|return AppModel(store: ArtStore(root: root).*progressFile: nil)|return AppModel()|' ColorWorld/App/App.swift
git diff --quiet && { echo "旧版的 makeModel 没改到"; exit 1; }
xcodegen
xcodebuild build -project ColorWorld.xcodeproj -scheme ColorWorld -configuration Release \
  -destination "id=$UDID" -derivedDataPath build-old > "$OUT/old-app.log" 2>&1 || { tail -40 "$OUT/old-app.log"; exit 1; }
rm -f "$OUT/old-app.log"

xcrun simctl uninstall "$UDID" $APP || true
xcrun simctl install "$UDID" build-old/Build/Products/Release-iphonesimulator/ColorWorld.app
xcrun simctl launch "$UDID" $APP -demo child
DOCS="$(xcrun simctl get_app_container "$UDID" $APP data)/Documents"
# 画完森林三样、过了守护者、在彩虹王国画完独角兽，最多等九分钟
for i in $(seq 1 108); do
  grep -q '"isAwake":true' "$DOCS/worlds/rainbow/unicorn/art.json" 2>/dev/null && break
  sleep 5
done
sleep 8
xcrun simctl io "$UDID" screenshot "$OUT/1-old.png"
xcrun simctl terminate "$UDID" $APP
sleep 2
# 旧版有小岛的：再搭一会儿房子，也要留得住
if [ -f ColorWorld/Island/IslandStore.swift ]; then
  xcrun simctl launch "$UDID" $APP -demo island
  sleep 100
  xcrun simctl io "$UDID" screenshot "$OUT/1-old-island.png"
  xcrun simctl terminate "$UDID" $APP
  sleep 2
  [ -s "$DOCS/worlds/_island/island.json" ] || { echo "旧版的小岛没存下来"; exit 1; }
fi
# 演示里没有小人，照旧版的格式放一份打扮好的：小人不出来了，她打扮过的样子也要留着
mkdir -p "$DOCS/worlds/_kid"
echo '{"hair":"bun","outfit":"star","fills":{"3":"#ff8fa3"},"isReady":true}' > "$DOCS/worlds/_kid/look.json"
cp "$DOCS/worlds/forest/rabbit/brush.png" "$DOCS/worlds/_kid/now.png"
cp -R "$DOCS" "$OUT/before"

# 直接装上去，不先删
xcrun simctl install "$UDID" "$NEW"
shot() { sleep "$2"; xcrun simctl io "$UDID" screenshot "$OUT/$1.png"; pgrep -x ColorWorld > /dev/null || { echo "::error::$1 时 App 不在了"; exit 1; }; }
xcrun simctl launch "$UDID" $APP; shot 2-new-home 30
xcrun simctl launch --terminate-running-process "$UDID" $APP -demo saved -world forest; shot 3-new-forest 75
xcrun simctl launch --terminate-running-process "$UDID" $APP -demo saved -world rainbow; shot 4-new-rainbow 75
if [ -f "$OUT/before/worlds/_island/island.json" ]; then
  xcrun simctl launch --terminate-running-process "$UDID" $APP -demo saved -world island; shot 5-new-island 40
fi
xcrun simctl terminate "$UDID" $APP
sleep 2
cp -R "$(xcrun simctl get_app_container "$UDID" $APP data)/Documents" "$OUT/after"
python3 "$HERE/tools/same-save.py" "$OUT/before" "$OUT/after" | tee "$OUT/result.txt"

# 存档坏了一点：只许丢坏的那几样
NOW="$(xcrun simctl get_app_container "$UDID" $APP data)/Documents"
rm -rf "$OUT/whole" && cp -R "$NOW" "$OUT/whole"
python3 "$HERE/tools/same-save.py" --break "$NOW" > "$OUT/broken.json"
cp "$OUT/broken.json" "$OUT/whole/broken.json"; cat "$OUT/broken.json"
xcrun simctl launch "$UDID" $APP; shot 6-broken-home 30
xcrun simctl launch --terminate-running-process "$UDID" $APP -demo saved -world rainbow; shot 7-broken-rainbow 75
xcrun simctl terminate "$UDID" $APP
sleep 2
cp -R "$(xcrun simctl get_app_container "$UDID" $APP data)/Documents" "$OUT/mended"
python3 "$HERE/tools/same-save.py" --broken "$OUT/whole" "$OUT/mended" | tee -a "$OUT/result.txt"
