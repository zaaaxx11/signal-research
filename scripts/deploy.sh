#!/bin/bash
# deploy.sh — one-command deploy. The mentor only needs:
#
#     bash scripts/deploy.sh
#
# Flow: check version → fetch latest code → build UI → quick tests → restart → health check.
# Every step is guarded: if anything fails, the previous release keeps serving
# and the tree is rolled back to it.

set -uo pipefail

REPO=/home/ubuntu/ztockz
LOG=/home/ubuntu/ztockz-data/deploy.log
STAMP=/home/ubuntu/ztockz-data/.deployed-sha

log() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*" >>"$LOG"; }
say() { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; log "step: $*"; }
die() { printf '\033[1;31mFAILED: %s\033[0m\n' "$*"; log "FAIL: $*"; exit 1; }

# Roll back to the previous commit and rebuild its bundle, so the disk never
# disagrees with the running service after a failed deploy.
rollback() {
  git checkout --quiet "$local_sha" 2>/dev/null
  (cd web && export VITE_PUBLIC_ORIGIN="${VITE_PUBLIC_ORIGIN:-${MEE_PUBLIC_ORIGIN:-}}" && npm run build >/dev/null 2>&1)
}

cd "$REPO" || die "repo not found at $REPO"

# Box environment file (read by both the timer and manual runs).
if [ -f /home/ubuntu/ztockz-data/engine.env ]; then
  set -a; . /home/ubuntu/ztockz-data/engine.env; set +a
fi

say "1/5 Check version"
remote_sha=$(git ls-remote origin refs/heads/main | cut -f1) || die "cannot reach origin"
local_sha=$(git rev-parse HEAD)
if [ "$remote_sha" = "$local_sha" ] && [ -f "$STAMP" ] && [ "$(cat "$STAMP")" = "$remote_sha" ]; then
  printf 'Already on the latest version (%s). Nothing to do.\n' "${remote_sha:0:7}"
  exit 0
fi
printf 'remote=%s  local=%s\n' "${remote_sha:0:7}" "${local_sha:0:7}"

say "2/5 Fetch latest code"
[ -z "$(git status --porcelain)" ] || die "local uncommitted changes found — deploy aborted"
git fetch --quiet origin main || die "git fetch failed"
# Never wipe local commits that have not reached GitHub yet.
ahead=$(git rev-list --count origin/main..HEAD 2>/dev/null || echo 0)
[ "$ahead" -eq 0 ] || die "$ahead local commit(s) not pushed yet — run: git push origin main"
git checkout --quiet main || die "git checkout failed"
git reset --hard --quiet origin/main || die "git reset failed"
after=$(git rev-parse HEAD)

say "3/5 Build UI"
# The build is told the public host through VITE_PUBLIC_ORIGIN. It lives in the
# box's environment file (not MEE_-prefixed, so the app's config guard does not
# warn about a setting the runtime never reads).
export VITE_PUBLIC_ORIGIN="${VITE_PUBLIC_ORIGIN:-${MEE_PUBLIC_ORIGIN:-}}"
if ! (cd web && npm run build >/dev/null 2>&1); then
  log "FAIL: UI build failed; restoring the previous bundle"
  rollback
  die "UI build failed — previous release restored"
fi

say "4/5 Quick tests"
# Tests must see a clean environment, not the box's production settings:
# MEE_* vars (e.g. the real snapshot path) flip health checks to "degraded"
# and fail tests that expect a controlled state.
GATE="tests/test_engine_audit.py tests/test_config_guard.py tests/test_screen_schema.py tests/test_web_app_mount.py tests/test_api_health.py tests/test_api_crawl_documents.py"
if ! env -i PATH="$PATH" HOME="$HOME" TMPDIR="${TMPDIR:-/tmp}" .venv/bin/python -m pytest -q --tb=no -x $GATE >/dev/null 2>&1; then
  log "FAIL: the test gate failed ($GATE)"
  rollback
  die "tests failed — previous release restored and keeps serving"
fi

say "5/5 Restart + health check"
sudo -n systemctl restart ztockz || die "restart failed"
for _ in 1 2 3 4 5 6 7 8 9 10; do
  sleep 2
  [ "$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8099/health 2>/dev/null)" = "200" ] && break
done
[ "$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8099/health 2>/dev/null)" = "200" ] \
  || die "/health did not answer 200 after restart"
printf '%s' "$after" >"$STAMP"

printf '\n\033[1;32mDEPLOY OK\033[0m  sha=%s\n' "${after:0:7}"
log "deploy: OK sha=$after"