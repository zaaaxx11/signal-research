# How to Deploy — Signal Research

Deploying is **one command**. Everything is automatic: fetch code → build UI → quick tests → restart → health check.

```bash
bash scripts/deploy.sh
```

When to run it: after a new commit lands on GitHub (`main`), or any time you want to make sure the server runs the latest version. If the server is already up to date, the script says so and stops by itself.

## What you see while it runs

```
==> 1/5 Check version          remote=76b86e8  local=0732bec
==> 2/5 Fetch latest code
==> 3/5 Build UI
==> 4/5 Quick tests
==> 5/5 Restart + health check

DEPLOY OK  sha=76b86e8
```

## If it fails

A red `FAILED: <reason>` message appears, and **the previous release keeps running** — the server never goes down because a deploy failed. The failed changes are also rolled back on disk (previous commit + previous UI bundle are restored).

| Message | Meaning | Fix |
|---|---|---|
| `local uncommitted changes found` | someone edited files directly on the server | run `git status` to see them, commit or discard first |
| `cannot reach origin` | GitHub is unreachable | check the network, try again later |
| `UI build failed` | an error in the frontend code | run `npm run build` manually inside `web/` to see it |
| `tests failed` | the quick test gate did not pass | run the failing test manually, e.g. `pytest -q tests/test_api_health.py` |
| `/health did not answer 200` | the service did not come back up after restart | `systemctl status ztockz` and `journalctl -u ztockz -n 50` |

Deploy history: `tail -50 /home/ubuntu/ztockz-data/deploy.log`

## What you do NOT need to do

- No manual `git pull` — the script fetches the code.
- No manual `npm run build` — the script builds the UI.
- No manual `systemctl restart` — the script restarts the service.
- Nothing at all if the message is `Already on the latest version`.

## Details (for the curious)

- Source of truth for the version: `main` on GitHub. The server is always aligned to `origin/main`.
- `VITE_PUBLIC_ORIGIN` is read from `/home/ubuntu/ztockz-data/engine.env` — the link-preview tags need absolute URLs, and that host is never written inside the repo.
- Quick tests: 6 contract files (`test_engine_audit`, `test_config_guard`, `test_screen_schema`, `test_web_app_mount`, `test_api_health`, `test_api_crawl_documents`) — done in under a minute.
- Rollback: if the build or the tests fail, the script checks out the previous commit and rebuilds its UI bundle, so the disk always matches the running service.
- The timers (`ztockz-deploy.timer` etc.) are deliberately NOT enabled: a restart is a human decision, not a schedule.
