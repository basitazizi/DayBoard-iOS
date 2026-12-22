#!/bin/bash
# Builds and runs the plain logic checks with the command-line Swift compiler on a Mac (Smart Scan uses ImageIO).
# Smart Scan core (DayBoard/Scan/Core) and its checks (Tests/ScanTests.swift, Tests/MatchTests.swift) are built in as well.
# The App Intents part of WidgetSnapshot.swift is cut off because it only exists on Apple systems.
set -euo pipefail
cd "$(dirname "$0")/.."
# The iPhone app must never contact an online AI service.
if grep -rnE "api/assistant|anthropic|openai|generativelanguage|gemini" DayBoard Shared DayBoardWidgets -i; then
  echo "FAIL: online AI found in the iPhone app"; exit 1
fi
# Calendars on the iPhone are look only: one file reads them, and nothing in it writes, logs or uploads.
if [ "$(grep -rl "^import EventKit" DayBoard Shared DayBoardWidgets)" != "DayBoard/Data/PhoneCalendars.swift" ] ||
   grep -nE "EKEvent\(|EKCalendar\(|EKReminder\(|saveCalendar|removeCalendar|\.commit\(|span:|print\(|Logger|NSLog|URLSession|supabase" DayBoard/Data/PhoneCalendars.swift; then
  echo "FAIL: iPhone calendars must stay read only and on the phone"; exit 1
fi
out=$(mktemp -d)
sed '/^\/\/ MARK: - The checkbox/,$d' Shared/WidgetSnapshot.swift | sed 's/^import AppIntents$//' > "$out/WidgetSnapshotCore.swift"
cp Tests/LogicTests.swift "$out/main.swift"
swiftc -swift-version 5 -o "$out/logic" DayBoard/Data/WeekLoad.swift DayBoard/Data/ReminderPlan.swift DayBoard/Data/PhoneEvents.swift DayBoard/Data/InsightMath.swift DayBoard/Auth/AppleRules.swift DayBoard/Onboarding/SetupRules.swift DayBoard/Scan/Core/*.swift Tests/ScanTests.swift Tests/MatchTests.swift Tests/InsightTests.swift Tests/AppleTests.swift Tests/SetupTests.swift Tests/ReminderTests.swift Tests/FreeTextTests.swift Tests/CalendarTests.swift "$out/WidgetSnapshotCore.swift" "$out/main.swift"
"$out/logic"
