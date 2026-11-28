#!/usr/bin/env bash
# PreToolUse(Bash) guard: blocks what ships the site. git push to master/main (a push to master
# deploys production), wrangler deploy/publish/rollback/secret changes, npm scripts that do those,
# MR merges and pipelines run on master. Reads the hook JSON on stdin; exit 2 (stderr goes to
# Claude) blocks. A speed bump against mistakes, not a sandbox: a script file or node code that
# does the same thing is not seen. Tests: bash .claude/hooks/test-guard-bash.sh
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
# shellcheck source=SCRIPTDIR/lib-cmd.sh
source "$HERE/lib-cmd.sh"
guard_read_input
cd "$GUARD_CWD" 2>/dev/null || true

block() {
    {
        echo "BLOCKED: $1"
        echo "  command segment: $2"
        echo "  Work on a branch; the owner merges. CI deploys with CLOUDFLARE_API_TOKEN, never run wrangler locally."
    } >&2
    exit 2
}

# An npm script's body, so `npm run deploy` is checked like the command it runs.
npm_script() {
    command -v jq >/dev/null 2>&1 || return 1
    jq -r --arg s "$1" '.scripts[$s] // empty' "$ROOT/package.json" 2>/dev/null
}

check() { # check COMMAND DEPTH
    local seg reason body s sub
    while IFS= read -r seg; do
        [ -n "$seg" ] || continue
        parse_seg "$seg"
        [ -n "$PROG" ] || continue
        if reason=$(git_push_reason 'master|main' "$GUARD_CWD"); then
            block "$reason. A push to master deploys the site to production (AGENTS.md). Push a branch and open an MR." "$seg"
        fi
        if reason=$(forge_reason 'master|main' "$GUARD_CWD"); then
            block "$reason. Merging or running master's pipeline deploys production." "$seg"
        fi
        case "$PROG" in
        wrangler | wrangler.js | wrangler.cjs | wrangler.mjs)
            has_arg deploy publish rollback && block "wrangler deploy/publish/rollback changes Cloudflare production. Deploys go through the CI deploy job on master." "$seg"
            has_arg secret && has_arg put delete bulk && block "wrangler secret changes production secrets" "$seg"
            ;;
        npm | pnpm | yarn | bun)
            sub=${ARGS[0]:-}
            case "$sub" in run | run-script) sub=${ARGS[1]:-} ;; esac
            if [ -n "$sub" ] && [ "$2" -lt 3 ]; then
                for s in "pre$sub" "$sub" "post$sub"; do
                    body=$(npm_script "$s") && [ -n "$body" ] && check "$body" $(($2 + 1))
                done
            fi
            ;;
        curl | wget | http | xh)
            printf '%s' "$seg" | grep -qE 'api\.cloudflare\.com/.*/pages/projects/.*/deployments' &&
                block "$PROG calls the Cloudflare Pages deployments API" "$seg"
            ;;
        esac
    done < <(printf '%s\n' "$1" | all_segments)
}
check "$GUARD_CMD" 0
exit 0
