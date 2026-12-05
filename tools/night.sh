#!/usr/bin/env bash
# Runs the Slow plan on the latest commit of each of the maintainer's open pull requests, one at a time:
# tools/test.sh --slow posts each result to GitHub as the commit's gate/slow status (#401).
#
# The UI tests take over the screen for several minutes each, so this runs at night, from a LaunchAgent
# in the maintainer's session (tools/night.plist, CONTRIBUTING.md): they need the logged-in session
# and the screen, which a LaunchDaemon or a GitHub runner wouldn't have.
#
# Only pull requests from this repository's own branches, opened by the account gh is logged in as, the
# maintainer's: anyone else's would run code nobody has read, with nobody at the Mac. A commit that
# already has a gate/slow result is skipped. Each runs in a worktree of its own, with the pull request's
# own tools/test.sh, as gate/fast does, and the worktree is removed after.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
cd "$repo"
echo "$(date '+%F %T') Night run"

# launchd runs a job it missed while the Mac slept as soon as it wakes, which would take the screen
# from whoever woke it. Run from a terminal, it doesn't wait.
idle=$(ioreg -c IOHIDSystem | awk '/HIDIdleTime/ && !found { print int($NF / 1000000000); found = 1 }')
if [[ ! -t 0 ]] && (( idle < 600 )); then
    echo "The Mac was used $idle seconds ago: not taking over the screen"
    exit 0
fi

git fetch --quiet origin
login=$(gh api user --jq .login)
pulls=$(gh pr list --author "$login" --state open --json number,headRefOid,isCrossRepository \
    --jq '.[] | select(.isCrossRepository | not) | "\(.number) \(.headRefOid)"')
while read -r number commit; do
    [[ -n $number ]] || continue
    state=$(gh api "repos/{owner}/{repo}/commits/$commit/status" \
        --jq '[.statuses[] | select(.context == "gate/slow")][0].state // ""')
    if [[ $state == success || $state == failure ]]; then
        echo "#$number: gate/slow is already $state on ${commit:0:7}"
        continue
    fi
    echo "#$number: the Slow plan on ${commit:0:7}"
    git fetch --quiet origin "pull/$number/head"
    worktree=$(mktemp -d)/SpektraMac
    git worktree add --quiet --detach "$worktree" "$commit"
    # Its result is on GitHub, and in what it prints. From /dev/null, so that nothing it runs reads the
    # rest of the list.
    "$worktree/tools/test.sh" --slow < /dev/null || true
    git worktree remove --force "$worktree"
done <<< "$pulls"
echo "$(date '+%F %T') Done"
