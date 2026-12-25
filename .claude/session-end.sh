#!/bin/bash
# Anthorum steps for /session:end (called with pre|post by the session plugin).
set -u
case "$1" in
  pre)
    # Nothing before the commit: tool/explore.sh rebuilds its map on demand.
    ;;
  post)
    # Work reaches main only through a pull request with green checks. Here the local main follows GitHub's.
    git fetch -q origin main 2>/dev/null || { echo "STOP: no answer from GitHub"; exit 1; }
    if [ "$(git branch --show-current)" = main ]; then
      git merge -q --ff-only origin/main || { echo "STOP: main has commits that GitHub has not; open a pull request"; exit 1; }
    else
      git fetch -q origin main:main 2>/dev/null || echo "main is open elsewhere or has its own commits: left as it is"
    fi
    ahead=$(git rev-list --count origin/main..HEAD)
    [ "$ahead" = 0 ] || echo "$ahead commits are not in main yet: they need a pull request"
    ;;
esac
