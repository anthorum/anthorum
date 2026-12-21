#!/bin/bash
# Anthorum steps for /session:end (called with pre|post by the session plugin).
set -u
case "$1" in
  pre)
    # Nothing before the commit: tool/explore.sh rebuilds its map on demand.
    ;;
  post)
    # main mirrors the working branch; fast-forward only. (w59-heal is gone from GitHub since 2026-12-10.)
    for b in main; do
      git fetch -q origin "$b" 2>/dev/null
      if git merge-base --is-ancestor "origin/$b" HEAD; then
        git push -q origin "HEAD:$b" && echo "pushed: $b"
      else
        echo "STOP: origin/$b has commits not in HEAD; not pushed"; exit 1
      fi
    done
    ;;
esac
