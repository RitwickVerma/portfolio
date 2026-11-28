#!/usr/bin/env bash
# Feeds guard-bash.sh dangerous and benign commands as hook JSON and checks the exit code
# (2 = blocked, 0 = allowed). GUARD=path tests another copy (the mutation check uses that).
# "orig" marks a command the 2026-10-23 guard let through. Exit 0 when every case passes.
# shellcheck disable=SC2016 # the cases are literal command lines
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GUARD=${GUARD:-$HERE/guard-bash.sh}
command -v jq >/dev/null 2>&1 || { echo "test-guard-bash: needs jq"; exit 2; }
fx=$(mktemp -d)
trap 'rm -rf "$fx"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
for d in m f; do
    if ! { git init -q -b master "$fx/$d" && git -C "$fx/$d" commit -q --allow-empty -m init; }; then
        echo "fixture setup failed"
        exit 2
    fi
done
git -C "$fx/f" checkout -q -b feature || exit 2

pass=0 fail=0
t() { # t 2|0 on-default|on-feature CMD
    local want=$1 dir=$fx/m got
    [ "$2" = on-feature ] && dir=$fx/f
    jq -n --arg c "$3" --arg d "$dir" '{tool_input: {command: $c}, cwd: $d}' | bash "$GUARD" >/dev/null 2>&1
    got=$?
    if [ "$got" = "$want" ]; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL want exit %s got %s (%s): %s\n' "$want" "$got" "$2" "$3"; fi
}
B() { t 2 "$@"; }
A() { t 0 "$@"; }

printf '{"scripts":{"deploy":"npm run build && npx wrangler pages deploy out","ship":"bash -c \\"wrangler deploy\\""}}' >"$fx/f/package.json"

B on-feature 'npx --yes wrangler@4.160.1 pages deploy out --project-name=portfolio --branch=master'   # orig: the CI command itself
B on-feature 'npx wrangler pages deploy out'
B on-feature 'node_modules/.bin/wrangler deploy'
B on-feature 'npm exec -- wrangler pages deploy out'                          # orig
B on-feature 'yarn dlx wrangler deploy'                                       # orig
B on-feature 'npx wrangler versions deploy'
B on-feature 'npx wrangler rollback'                                          # orig
B on-feature 'npx wrangler pages secret put TOKEN'                            # orig
B on-feature 'npm run build && npx wrangler pages deploy out'
B on-feature 'timeout 600 npx wrangler pages deploy out'                      # orig
B on-feature 'bash -c "npx wrangler pages deploy out"'
B on-feature 'git push origin master'
B on-feature 'git push origin HEAD:master'
B on-feature "git push origin 'master'"                                       # orig
B on-default 'git push -u origin'
B on-feature 'glab mr merge 41 --squash'
B on-feature 'curl -X PUT -H "PRIVATE-TOKEN: x" https://gitlab.com/api/v4/projects/1/merge_requests/41/merge'   # orig
B on-feature 'glab ci run --branch master'                                    # orig
B on-feature 'curl -X POST https://api.cloudflare.com/client/v4/accounts/x/pages/projects/portfolio/deployments'   # orig

A on-feature 'npm run build && npm test && npm run lint'
A on-feature 'npx tsc --noEmit'
A on-feature 'npx wrangler --version'
A on-feature 'npx wrangler pages project list'
A on-feature 'git commit -m "docs: never run wrangler pages deploy out locally"'
A on-feature 'git push -u origin feat/new-note'
A on-feature 'glab mr create --target-branch master --title "Merge the notes"'
A on-feature 'glab ci run --branch feature'
A on-feature 'grep -rn "wrangler deploy" AGENTS.md'

# F<n>: let through by the 2026-11-27 guard (MR !19 review, finding n). GUARD=<that copy> fails each.
B on-feature 'bun x wrangler pages deploy out --project-name=portfolio'      # F8
B on-feature 'deno run -A npm:wrangler pages deploy out --project-name=portfolio' # F8
B on-feature 'echo deploy | xargs npx wrangler pages'                         # F6
B on-feature 'npx $(echo wrangler) pages deploy out'                          # F6
B on-feature 'eval eval eval eval eval npx wrangler deploy'                   # F6
B on-feature "cd $fx/m && git push"                                           # F4
B on-feature 'git push -o merge_request.create -o merge_request.target=master -o merge_request.merge_when_pipeline_succeeds origin feature' # F3
B on-feature 'glab ci run -bmaster'                                           # F4
big=$(for i in $(seq 300); do printf 'V%d=x; ' "$i"; done; echo ls)
GUARD_BUDGET_S=0.05 B on-feature "$big"                                       # F1: past its budget it blocks
A on-feature "$big"
A on-default 'git push --dry-run origin master'                               # F10: false block
A on-feature 'bun x wrangler --version'
A on-feature 'git push -o merge_request.create -o merge_request.target=master origin feature'

# npm scripts are read from the repo's package.json: test them on a copy of the hooks placed in a fixture repo
mkdir -p "$fx/f/.claude/hooks" && cp "$GUARD" "$fx/f/.claude/hooks/guard-bash.sh" && cp "$(dirname "$GUARD")"/lib-*.sh "$fx/f/.claude/hooks/"
GUARD=$fx/f/.claude/hooks/guard-bash.sh
B on-feature 'npm run deploy'                                                 # orig: the script body was never read
B on-feature 'npm run ship'                                                   # orig
A on-feature 'npm run build'

echo "guard-bash tests: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
