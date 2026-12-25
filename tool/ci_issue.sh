#!/bin/sh
# One open issue for as long as a check on main stays bad. Called by the
# workflows pictures.yml and integration.yml; needs GH_TOKEN with issues: write.
#
#   tool/ci_issue.sh bad  TITLE TEXT    # open the issue, or renew its text
#   tool/ci_issue.sh good TITLE         # close it when it is open
set -eu
state=$1
export TITLE="$2"
export GH_REPO="$GITHUB_REPOSITORY"
run="$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID"
issue=$(gh issue list --state open --limit 1000 --json number,title \
  --jq '[.[] | select(.title == env.TITLE) | .number][0] // empty')
case "$state" in
  bad)
    body="$3
Run: $run. The next good run closes this issue."
    if [ -n "$issue" ]; then
      gh issue edit "$issue" --body "$body"
    else
      gh issue create --title "$TITLE" --body "$body"
    fi ;;
  good)
    [ -z "$issue" ] || gh issue close "$issue" --comment "Good again: $run" ;;
  *) echo "usage: $0 bad|good TITLE [TEXT]" >&2; exit 2 ;;
esac
