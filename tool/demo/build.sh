#!/bin/zsh
set -e
D=${0:A:h}
mkdir -p "$D/out/bin/Canvas.app/Contents/MacOS"
swiftc -O -o "$D/out/bin/demo" "$D/demo.swift"
swiftc -O -o "$D/out/bin/stop" "$D/stop.swift"
cp "$D/canvas-Info.plist" "$D/out/bin/Canvas.app/Contents/Info.plist"
swiftc -O -o "$D/out/bin/Canvas.app/Contents/MacOS/Canvas" "$D/canvas.swift"
codesign -s - -f "$D/out/bin/Canvas.app"
