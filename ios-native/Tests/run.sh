#!/bin/bash
# Builds and runs the plain logic checks with the command-line Swift compiler on a Mac (Smart Scan uses ImageIO).
# Smart Scan core (DayBoard/Scan/Core) and its checks (Tests/ScanTests.swift, Tests/MatchTests.swift) are built in as well.
# The App Intents part of WidgetSnapshot.swift is cut off because it only exists on Apple systems.
set -euo pipefail
cd "$(dirname "$0")/.."
out=$(mktemp -d)
sed '/^\/\/ MARK: - The checkbox/,$d' Shared/WidgetSnapshot.swift | sed 's/^import AppIntents$//' > "$out/WidgetSnapshotCore.swift"
cp Tests/LogicTests.swift "$out/main.swift"
swiftc -swift-version 5 -o "$out/logic" DayBoard/Data/WeekLoad.swift DayBoard/Data/InsightMath.swift DayBoard/Auth/AppleRules.swift DayBoard/Onboarding/SetupRules.swift DayBoard/Scan/Core/*.swift Tests/ScanTests.swift Tests/MatchTests.swift Tests/InsightTests.swift Tests/AppleTests.swift Tests/SetupTests.swift "$out/WidgetSnapshotCore.swift" "$out/main.swift"
"$out/logic"
