#!/usr/bin/env bash
# PreToolUse(Bash) guard: blocks what ships the site. git push to master/main (a push to master
# deploys production) or with auto-merge, wrangler deploy/publish/rollback/secret changes, npm
# scripts that do those, MR merges and pipelines run on master. Reads the hook JSON on stdin; exit 2
# (stderr goes to Claude) blocks, and so does a check that times out or fails.
# A speed bump against mistakes, not a sandbox: writing a script and running it, node -e code and
# base64 | bash go past it. Branch protection on master is the real control.
# Tests: bash .claude/hooks/test-guard-bash.sh
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
# shellcheck source=SCRIPTDIR/lib-cmd.sh
source "$HERE/lib-cmd.sh"
guard_budget "${GUARD_BUDGET_S:-8}"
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
        lc_unchecked && block "$LC_REASON" "$seg"
        case "$PROG" in
        git)
            if reason=$(git_push_reason 'master|main' "$GUARD_CWD"); then
                block "$reason. A push to master deploys the site to production (AGENTS.md). Push a branch and open an MR." "$seg"
            fi
            ;;
        glab | gh | curl | wget | http | https | xh)
            if reason=$(forge_reason 'master|main' "$GUARD_CWD"); then
                block "$reason. Merging or running master's pipeline deploys production." "$seg"
            fi
            ;;
        esac
        case "$PROG" in
        wrangler | wrangler.js | wrangler.cjs | wrangler.mjs)
            [ "$SEG_OPAQUE" = 1 ] && block "wrangler arguments that are not literal words (a \$variable, \$( ), xargs) cannot be checked; write them out" "$seg"
            has_arg deploy publish rollback && block "wrangler deploy/publish/rollback changes Cloudflare production. Deploys go through the CI deploy job on master." "$seg"
            has_arg secret && has_arg put delete bulk && block "wrangler secret changes production secrets" "$seg"
            ;;
        npm | pnpm | yarn | bun)
            [ "$SEG_OPAQUE" = 1 ] && block "$PROG arguments that are not literal words cannot be checked against package.json" "$seg"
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
