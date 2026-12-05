#!/usr/bin/env bash
# Runs SpektraMac's tests and fails unless every one of them ran and passed: tools/test.sh [--ui].
#
# Runs the engine's tests, optimized as CONTRIBUTING.md says, and the app's tests in AppTests/. With
# --ui, the UI tests too, which take over the screen for about four minutes. Fails when a test fails,
# when one was cancelled or skipped, or when none ran: Swift Testing calls a run "passed" with parity
# tests cancelled for want of their reference data, and xcodebuild says TEST SUCCEEDED when its filter
# matches nothing. Prints what failed and what didn't run; the full logs stay in the folder it names.
#
# golden/ isn't in the repository, so a worktree has none: unless SPEKTRA_GOLDEN is set, the parity
# tests read the main checkout's.
#
# xcodebuild test registers the Debug SpektraMac.app it builds, and the UI tests' runner, with Launch
# Services, and Spotlight finds them, so they show beside the installed app. The script unregisters
# and deletes them; the next run makes them again from what's built.
#
# Its result goes to GitHub as the gate/fast status of the commit it tested, which main's rules
# require before a merge (#401): only when nothing is uncommitted, before the run and after it, and
# the commit is on GitHub. Two runs at once, as agents in two worktrees make, would share the GPU and
# run two copies of the app, so one waits for the other.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
logs=$(mktemp -d)
status=0

case "${1:-}" in
    --ui) tests=(-only-testing:SpektraMacTests -only-testing:SpektraMacUITests) ;;
    "") tests=(-only-testing:SpektraMacTests) ;;
    *) echo "usage: tools/test.sh [--ui]"; exit 2 ;;
esac

git_directory=$(git -C "$repo" rev-parse --path-format=absolute --git-common-dir)
# In the repository's .git, which every worktree shares.
exec 9> "$git_directory/spektra-test.lock"
if ! lockf -s -t 0 9; then
    echo "Waiting for another tools/test.sh run to finish"
    lockf 9
fi
# What the tests run is given 9>&- below, so nothing they leave running, such as Xcode's build
# service, keeps the lock after the script ends.

# Whether the repository is as it was when the run began: nothing uncommitted, and the same commit.
unchanged() {
    [[ -z $(git -C "$repo" status --porcelain) && $(git -C "$repo" rev-parse HEAD) == "$commit" ]]
}
post_status() {
    (cd "$repo" && gh api "repos/{owner}/{repo}/statuses/$commit" -f context=gate/fast \
        -f state="$1" -f description="$2" --silent)
}
commit=$(git -C "$repo" rev-parse HEAD)
if [[ -n $(git -C "$repo" status --porcelain) ]]; then
    no_status="there are uncommitted changes"
elif ! (cd "$repo" && gh api "repos/{owner}/{repo}/commits/$commit" --silent 2> /dev/null); then
    no_status="${commit:0:7} isn't on GitHub: push it, then run this again"
else
    no_status=""
    post_status pending "Running tools/test.sh" || no_status="posting to GitHub failed"
fi

export SPEKTRA_GOLDEN=${SPEKTRA_GOLDEN:-$(dirname "$git_directory")/golden}
# A test with arguments whose every case is cancelled is reported as passed, so missing reference data
# fails the parity tests here instead (goldenFile in Compare.swift).
export SPEKTRA_GOLDEN_REQUIRED=1

echo "The engine's tests, about a minute"
if swift test -c release -Xswiftc -enable-testing --package-path "$repo/Engine" > "$logs/engine.log" 2>&1 9>&-; then
    if ! grep '^✔ Test run with [1-9]' "$logs/engine.log"; then
        echo "No engine test ran"
        status=1
    fi
else
    echo "The engine's tests failed:"
    # Each issue, with the line after it that says what it was, and the build's errors.
    grep -E -A1 '^✘ .* recorded an issue|: error: ' "$logs/engine.log" | grep -v '^--$' > "$logs/engine-issues.txt" || true
    head -40 "$logs/engine-issues.txt"
    if (( $(wc -l < "$logs/engine-issues.txt") > 40 )); then
        echo "… and more in engine.log"
    fi
    grep '^✘ Test run with' "$logs/engine.log" || tail -20 "$logs/engine.log"
    status=1
fi
# Swift Testing marks a cancelled or skipped test with ➜.
not_run=$(grep '^➜' "$logs/engine.log" || true)
if [[ -n $not_run ]]; then
    echo "Engine tests that didn't run:"
    echo "$not_run"
    status=1
fi

echo "The app's tests"
xcodebuild_passed=true
xcodebuild test -project "$repo/SpektraMac.xcodeproj" -scheme SpektraMac -destination 'platform=macOS' \
    -resultBundlePath "$logs/app.xcresult" "${tests[@]}" > "$logs/app.log" 2>&1 9>&- || xcodebuild_passed=false
# The result bundle, not the text log, which can cut a Swift Testing line short at the end of a run.
summary=$(xcrun xcresulttool get test-results summary --path "$logs/app.xcresult" 2> /dev/null || echo '{}')
count=$(jq -r '.totalTestCount // 0' <<< "$summary")
failures=$(jq -r '.testFailures[]? | "✘ \(.testIdentifierString): \(.failureText)"' <<< "$summary")
skipped=$(xcrun xcresulttool get test-results tests --path "$logs/app.xcresult" 2> /dev/null \
    | jq -r '.. | objects | select(.nodeType? == "Test Case" and .result == "Skipped") | "➜ \(.nodeIdentifier)"' || true)
if [[ -n $failures ]]; then
    echo "The app's tests failed:"
    echo "$failures"
    status=1
elif ! $xcodebuild_passed; then
    echo "xcodebuild failed:"
    grep ': error: ' "$logs/app.log" | sort -u || tail -20 "$logs/app.log"
    status=1
elif (( count == 0 )); then
    echo "No app test ran"
    status=1
else
    echo "$count app tests passed"
fi
if [[ -n $skipped ]]; then
    echo "App tests that didn't run:"
    echo "$skipped"
    status=1
fi

products=$(xcodebuild -project "$repo/SpektraMac.xcodeproj" -scheme SpektraMac -configuration Debug -showBuildSettings 2> /dev/null 9>&- \
    | awk -F ' = ' '$1 ~ /^ *BUILT_PRODUCTS_DIR$/ && !found { print $2; found = 1 }' || true)
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
for app in "$products/SpektraMac.app" "$products/SpektraMacUITests-Runner.app"; do
    if [[ -d $app ]]; then
        # Fails, with -10814, for a copy that isn't registered: nothing to undo then.
        "$lsregister" -u "$app" 2> /dev/null || true
        rm -rf "$app"
    fi
done

echo "Logs: $logs"
if (( status == 0 )); then
    echo "Every test ran and passed"
fi
# Posting leaves the run's result as it is, even when it fails.
if [[ -n $no_status ]]; then
    echo "No gate/fast status on GitHub: $no_status"
elif ! unchanged; then
    post_status error "The repository changed during the run: run tools/test.sh again" || true
    echo "No gate/fast status on GitHub: the repository changed during the run"
elif (( status == 0 )); then
    engine_count=$(grep -o '^✔ Test run with [0-9]*' "$logs/engine.log" | grep -o '[0-9]*$' || true)
    if post_status success "${engine_count:-?} engine and $count app tests ran and passed"; then
        echo "gate/fast: success on ${commit:0:7}"
    else
        echo "Posting gate/fast to GitHub failed"
    fi
else
    if post_status failure "Tests failed or didn't run: see tools/test.sh's output"; then
        echo "gate/fast: failure on ${commit:0:7}"
    else
        echo "Posting gate/fast to GitHub failed"
    fi
fi
exit $status
