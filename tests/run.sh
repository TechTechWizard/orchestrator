#!/bin/sh
# Offline tests for the watchers in orchestrator/bin: await, await-ci and await-job.
#
#   sh tests/run.sh               run every case against orchestrator/bin
#   BIN=<dir> sh tests/run.sh     run the same cases against another copy of the tools
#
# Every case replays a stop that once cost a run hours, on saved inputs: pane texts and
# state sequences for a stub herdr, GitLab answers for a stub glab (both in tests/stubs,
# put first on the PATH). Nothing here talks to herdr or GitLab. A case passes when the
# tool exits with the expected code and its output contains the expected text.

set -u

here=$(cd "$(dirname "$0")" && pwd)
BIN="${BIN:-$here/../orchestrator/bin}"
fixtures="$here/fixtures"
export PATH="$here/stubs:$BIN:$PATH"
export AWAIT_POLL=0.05 AWAIT_SETTLE=0.05
fast="--interval 0.05"

pass=0
fail=0

# check <case> <agents|gitlab fixture dir> <expected exit> <expected text> -- <command ...>
check() {
    name="$1"; fixture="$2"; want_code="$3"; want_text="$4"; shift 5
    STUB_STATE=$(mktemp -d)
    export STUB_STATE AWAIT_STATE_DIR="$STUB_STATE"
    export HERDR_FIXTURE="$fixtures/agents/$fixture" GLAB_FIXTURE="$fixtures/gitlab/$fixture"
    out=$("$@" 2>&1)
    code=$?
    rm -rf "$STUB_STATE"
    if [ "$code" = "$want_code" ] && printf '%s' "$out" | grep -Fq -- "$want_text"; then
        pass=$((pass + 1))
        printf 'ok    %-34s exit %s\n' "$name" "$code"
    else
        fail=$((fail + 1))
        printf 'FAIL  %-34s exit %s, expected %s and "%s"\n' "$name" "$code" "$want_code" "$want_text"
    fi
    printf '%s\n' "$out" | sed 's/^/        /'
}

echo "== incident 1: a background command is not a question, and its end is not a stop"
check 1a-background-shell 1a-background-shell 0 "tester-1 stopped — state: done | DONE: closing line: СТАТУС: ГОТОВО" -- \
    await tester-1 --quiet --timeout 20
check 1b-race-after-background 1b-race-after-background 0 "tester-1 stopped — state: done | DONE" -- \
    await tester-1 --quiet --timeout 20
check 1c-background-grace 1c-background-grace 3 "a background command has been running for" -- \
    await tester-1 --quiet --timeout 20 --bg-grace 0

echo "== incident 2: a permission prompt is its own verdict"
check 2-permission-prompt 2-permission-prompt 4 "back-1 stopped — state: blocked | PERMISSION: state blocked: a permission prompt" -- \
    await back-1 --quiet --timeout 20

echo "== incident 3: a deploy job is waited for by id, after a finished job, or by time"
check 3a-running-job-as-mark 3-rollout-job 2 "await-job --id 5012" -- \
    await-job --name deploy:development --after-job 5012 $fast --timeout 20
check 3b-running-job-by-id 3-rollout-job 0 "job 5012 deploy:development success" -- \
    await-job --id 5012 $fast --timeout 20
check 3c-after-finished-job 3-rollout-job 0 "job 5012 deploy:development success" -- \
    await-job --name deploy:development --after-job 5004 $fast --timeout 20
check 3d-since-time 3-rollout-job 0 "job 5012 deploy:development success" -- \
    await-job --name deploy:development --since 2026-01-10T21:00:00Z $fast --timeout 20

echo "== incident 4: idle with a closing line is a finished agent"
check 4-idle-not-done 4-idle-not-done 0 "reviewer-1 stopped — state: idle | DONE: closing line: СТАТУС: ГОТОВО" -- \
    await reviewer-1 --quiet --timeout 20

echo "== incident 5: a file name is not a sha"
check 5-not-a-sha 5-not-a-sha 2 "is not a commit sha" -- \
    await-ci --mr 17 --sha "docs/rules/usage.md" $fast --timeout 20

echo "== incident 6: the closing line under a recap, a short sha against a full one"
check 6a-status-under-recap 6a-status-under-recap 0 "reviewer-1 stopped — state: done | DONE: closing line: СТАТУС: ГОТОВО" -- \
    await reviewer-1 --quiet --timeout 20
check 6b-short-sha 6b-short-sha 0 "pipeline 4101 success 1958d8a3c4e5f60718293a4b5c6d7e8f90a1b2c3 MR !17 merge status mergeable" -- \
    await-ci --mr 17 --sha 1958d8a $fast --timeout 20

echo "== the rest of the contract"
check multi-first-stop multi-first-stop 0 "still working: back-1" -- \
    await back-1 back-2 --quiet --timeout 20
check ci-failed ci-failed 3 "failed job 7002 test phpstan" -- \
    await-ci --mr 18 --sha 1958d8a3 $fast --timeout 20
check ci-canceled-ref ci-canceled-ref 4 "pipeline 4120 canceled" -- \
    await-ci --project group/app --ref feature/x --sha 1958D8A3C4E5F60718293A4B5C6D7E8F90A1B2C3 $fast --timeout 20
check ci-timeout ci-timeout 5 "no final pipeline status" -- \
    await-ci --mr 19 --sha 1958d8a $fast --timeout 1
check ci-merge-checking ci-merge-checking 0 "merge status mergeable" -- \
    await-ci --mr 20 --sha 1958d8a $fast --timeout 20

echo
echo "$pass passed, $fail failed"
[ "$fail" = 0 ]
