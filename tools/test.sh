#!/usr/bin/env bash
# Runs SpektraMac's tests and fails unless every one of them ran and passed: tools/test.sh [--slow].
#
# Runs one of the SpektraMac scheme's test plans, which hold each run's settings (CONTRIBUTING.md, Test
# plans): Fast, the engine's tests and the app's logic tests, or with --slow, Slow, the UI tests, which
# take over the screen for about sixteen and a half minutes. Fails when a test fails, when a test or one of its
# arguments was cancelled or skipped, or when a target of the plan ran no test: Xcode calls a run passed with tests
# skipped, as the parity tests are without their reference data, and says TEST SUCCEEDED when a filter
# matches nothing. Prints what failed and what didn't run; the full log and the result bundle stay in the
# folder it names.
#
# The plans run in Release, as the engine's parity tests take about six times as long unoptimized. A plan
# can't choose a build configuration, and Release isn't built for the tests' @testable imports, so both are
# set here. The scheme's Test action stays on Debug, so that Product › Test builds in Xcode.
#
# golden/ isn't in the repository, so a worktree has none: unless SPEKTRA_GOLDEN is set, the parity
# tests read the main checkout's.
#
# xcodebuild test registers the SpektraMac.app it builds, and the UI tests' runner, with Launch
# Services, and Spotlight finds them, so they show beside the installed app. The script unregisters
# and deletes them; the next run makes them again from what's built.
#
# The Fast plan's result goes to GitHub as the gate/fast status of the commit it tested, which main's rules
# require before a merge (#401): only when nothing is uncommitted, before the run and after it, and
# the commit is on GitHub. Two runs at once, as agents in two worktrees make, would share the GPU and
# run two copies of the app, so one waits for the other.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
logs=$(mktemp -d)
status=0

case "${1:-}" in
    --slow) plan=Slow ;;
    "") plan=Fast ;;
    *) echo "usage: tools/test.sh [--slow]"; exit 2 ;;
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
if [[ $plan != Fast ]]; then
    no_status="the $plan plan records none"
elif [[ -n $(git -C "$repo" status --porcelain) ]]; then
    no_status="there are uncommitted changes"
elif ! (cd "$repo" && gh api "repos/{owner}/{repo}/commits/$commit" --silent 2> /dev/null); then
    no_status="${commit:0:7} isn't on GitHub: push it, then run this again"
else
    no_status=""
    post_status pending "Running tools/test.sh" || no_status="posting to GitHub failed"
fi

# xcodebuild hands the tests each TEST_RUNNER_ variable without its prefix.
export TEST_RUNNER_SPEKTRA_GOLDEN=${SPEKTRA_GOLDEN:-$(dirname "$git_directory")/golden}

echo "The $plan plan's tests"
xcodebuild_passed=true
xcodebuild test -project "$repo/SpektraMac.xcodeproj" -scheme SpektraMac -testPlan "$plan" -destination 'platform=macOS' \
    -configuration Release ENABLE_TESTABILITY=YES -resultBundlePath "$logs/$plan.xcresult" > "$logs/$plan.log" 2>&1 9>&- \
    || xcodebuild_passed=false
# The result bundle, not the text log, which can cut a Swift Testing line short at the end of a run.
summary=$(xcrun xcresulttool get test-results summary --path "$logs/$plan.xcresult" 2> /dev/null || echo '{}')
tests=$(xcrun xcresulttool get test-results tests --path "$logs/$plan.xcresult" 2> /dev/null || echo '{}')
failures=$(jq -r '.testFailures[]? | "✘ \(.testIdentifierString): \(.failureText)"' <<< "$summary")
# A test whose arguments were cancelled only in part shows as passed: its arguments say which didn't run.
not_run=$(jq -r '.. | objects | select(.nodeType? == "Test Case") | . as $test
    | if .result == "Passed" then
        .children[]? | select(.nodeType == "Arguments" and .result != "Passed") | "➜ \($test.nodeIdentifier) \(.name): \(.result)"
    elif .result != "Failed" then "➜ \(.nodeIdentifier): \(.result)"
    else empty end' <<< "$tests")
if [[ -n $failures ]]; then
    echo "Tests failed:"
    echo "$failures"
    status=1
elif ! $xcodebuild_passed; then
    echo "xcodebuild failed:"
    grep ': error: ' "$logs/$plan.log" | sort -u || tail -20 "$logs/$plan.log"
    status=1
fi
if [[ -n $not_run ]]; then
    echo "Tests that didn't run:"
    echo "$not_run"
    status=1
fi
targets=$(jq -r '.testTargets[] | select(.enabled != false) | .target.name' "$repo/$plan.xctestplan")
ran=""
for target in $targets; do
    count=$(jq --arg target "$target" \
        '[.testNodes[]?.children[]? | select(.name == $target) | .. | objects | select(.nodeType? == "Test Case")] | length' <<< "$tests")
    if (( count == 0 )); then
        echo "No test in $target ran"
        status=1
    fi
    ran+="${ran:+, }$count in $target"
done

products=$(xcodebuild -project "$repo/SpektraMac.xcodeproj" -scheme SpektraMac -configuration Release -showBuildSettings 2> /dev/null 9>&- \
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
    echo "Every test ran and passed: $ran"
fi
# Posting leaves the run's result as it is, even when it fails.
if [[ -n $no_status ]]; then
    echo "No gate/fast status on GitHub: $no_status"
elif ! unchanged; then
    post_status error "The repository changed during the run: run tools/test.sh again" || true
    echo "No gate/fast status on GitHub: the repository changed during the run"
elif (( status == 0 )); then
    if post_status success "Every test ran and passed: $ran"; then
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
