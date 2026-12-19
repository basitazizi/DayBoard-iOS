#!/bin/bash
# Builds and runs the plain logic checks with the command-line Swift compiler (macOS or Linux).
# The App Intents part of WidgetSnapshot.swift is cut off because it only exists on Apple systems.
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d)
sed '/^\/\/ MARK: - The checkbox/,$d' Shared/WidgetSnapshot.swift | sed 's/^import AppIntents$//' > "$out/WidgetSnapshotCore.swift"
cp Tests/LogicTests.swift "$out/main.swift"
swiftc -swift-version 5 -o "$out/logic" DayBoard/Data/WeekLoad.swift "$out/WidgetSnapshotCore.swift" "$out/main.swift"
"$out/logic"
