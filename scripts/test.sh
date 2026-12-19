#!/bin/bash
# Run everything: package tests, then app unit tests (and UI tests with --ui) on a dedicated simulator.
#
#   scripts/test.sh          # swift test + app unit tests
#   scripts/test.sh --ui     # ... plus UI tests
#
# Uses its own simulator, "Tangibility iPhone 17" (iPhone 17 Pro, newest iOS runtime), created if
# missing and booted if needed. Other simulators are never touched. Read the exit status.
set -uo pipefail
cd "$(dirname "$0")/.."
SIM_NAME="Tangibility iPhone 17"
LOG=${TEST_LOG:-${TMPDIR:-/tmp}/tangibility-tests.log}

UDID=$(xcrun simctl list devices available -j | python3 -c "
import json,sys
for rt,devs in json.load(sys.stdin)['devices'].items():
    for d in devs:
        if d['name']=='$SIM_NAME': print(d['udid']); sys.exit()
")
if [[ -z "$UDID" ]]; then
    RUNTIME=$(xcrun simctl list runtimes -j | python3 -c "
import json,sys
r=[x for x in json.load(sys.stdin)['runtimes'] if x['isAvailable'] and x['identifier'].startswith('com.apple.CoreSimulator.SimRuntime.iOS')]
r.sort(key=lambda x:[int(p) for p in x['version'].split('.')])
print(r[-1]['identifier'])
")
    UDID=$(xcrun simctl create "$SIM_NAME" com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro "$RUNTIME")
fi
xcrun simctl bootstatus "$UDID" -b >/dev/null 2>&1

echo "== swift test"
swift test 2>&1 | tail -5 || exit 1
[[ ${PIPESTATUS[0]} -eq 0 ]] || { echo "swift test failed"; exit 1; }

ONLY=(-only-testing:TangibilityTests)
[[ "${1:-}" == "--ui" ]] && ONLY=()
echo "== app tests on $SIM_NAME ($UDID)"
(cd app && command -v xcodegen >/dev/null && xcodegen generate --quiet)
xcodebuild test -project app/Tangibility.xcodeproj -scheme Tangibility -configuration Fast -destination "id=$UDID" \
    ${ONLY[@]+"${ONLY[@]}"} > "$LOG" 2>&1
status=$?
grep -E "^(✔|✘|Test Case .*(passed|failed)|.*error:|\*\* TEST)" "$LOG" | tail -40
grep -cE "Test Case .* passed" "$LOG" | sed 's/^/app tests passed: /'
echo "log: $LOG  exit: $status"
exit $status
