#!/usr/bin/env bash
# Puts the report/ folder on a branch of its own (replacing what was there).   publish-report.sh <branch> <status>
# Needs TOKEN, GITHUB_SHA and GITHUB_REPOSITORY, which GitHub Actions provides.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p report
echo "$GITHUB_SHA $2 $(date -u +%H:%M:%S)" > report/commit.txt
for log in engine helper build check build-ipa; do [ -f "$log.log" ] && tail -c 9000 "$log.log" > "report/$log-log.txt" || true; done
WORK="$(mktemp -d)"
cp -R report/. "$WORK"/
cd "$WORK"
git init -q -b "$1" && git add -A
git -c user.name=duoize-ci -c user.email=ci@users.noreply.github.com commit -qm "$2 ($GITHUB_SHA)"
git push -qf "https://x-access-token:${TOKEN}@github.com/${GITHUB_REPOSITORY}.git" "$1"
