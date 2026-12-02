#!/usr/bin/env bash
# Waits for the verify-release run of a published release, the check the release workflow
# runs on `release: published`, and dispatches `verify` when the publish started none, which
# a publish made with a GITHUB_TOKEN does. make release-publish runs it after publish, and
# make release-watch runs it alone (docs/releasing.md, After publish).
#
#   etc/release-watch.sh TAG
#
# Exit 0 once the run concluded success, with its URL on stdout; 1 when it concluded anything
# else, with the "After publish" steps on stderr; 2 on usage, a bad tag or a bad
# TN_P2P_ALLOW_WAIT; 3 when gh failed three times or the run did not finish. A dry run
# (RELEASE_DRY_RUN=1) makes no gh call, and TN_P2P_ALLOW_WAIT=0 makes none either: it prints
# the steps for doing this by hand and exits 0. The run is looked for during TN_WAIT_GRACE
# seconds, every TN_WAIT_POLL seconds, both from release.conf, as sign waits for the CI
# rebuild. release.conf is bash 3.2, and so is this file.
set -eu

ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
CONF=$ROOT/release.conf
REPO_RE='^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'

die() {
    local code=$1
    shift
    printf 'error: %s\n' "$*" >&2
    exit "$code"
}

info() { printf '%s\n' "$*" >&2; }

# gh_run ARGS...: gh ARGS, three attempts with 5 seconds between them, exit 3 after the third
gh_run() {
    local attempt=1 out
    while :; do
        if out=$(gh "$@"); then
            if [ -n "$out" ]; then printf '%s\n' "$out"; fi
            return 0
        fi
        [ "$attempt" -lt 3 ] || die 3 "gh $1 $2 failed after 3 attempts"
        attempt=$((attempt + 1))
        sleep 5
    done
}

# manual: the steps of docs/releasing.md, After publish, for doing by hand what this script
# does, on stderr
manual() {
    cat >&2 <<EOF
The release $TAG is public. Confirm that a verify-release run exists for it, then wait for it:
  gh run list --repo $REPO --workflow $TN_REBUILD_WORKFLOW --event release --branch $TAG
  gh run watch <run-id> --repo $REPO --exit-status
A publish made with a GITHUB_TOKEN starts no run; then start one, and find it with --event workflow_dispatch:
  gh workflow run $TN_REBUILD_WORKFLOW --repo $REPO --ref main -f tag=$TAG -f mode=verify
A run that failed on a download (exit 3 in its log) can be re-run: gh run rerun <run-id> --repo $REPO
Any other red run makes the release untrusted: do not pin the release, say so at the top of
its notes, fix the cause in the next patch version and tell the operators (docs/releasing.md,
After publish).
EOF
}

# poll EVENT SELECT: the newest run of TN_REBUILD_WORKFLOW with EVENT that the jq test SELECT
# keeps, as "id status conclusion url", polled every TN_WAIT_POLL seconds for TN_WAIT_GRACE
# seconds; nothing when none appeared. The list is captured before the first line is taken,
# so a gh failure ends the script rather than the pipeline.
poll() {
    local event=$1 pick=$2 runs line start
    start=$(date +%s)
    while :; do
        runs=$(gh_run run list --repo "$REPO" --workflow "$TN_REBUILD_WORKFLOW" --event "$event" \
            --json databaseId,status,conclusion,headBranch,createdAt,url \
            --jq '.[] | select('"$pick"') | "\(.databaseId) \(.status) \(.conclusion) \(.url)"') || exit
        line=$(printf '%s\n' "$runs" | awk 'NR == 1')
        if [ -n "$line" ]; then
            printf '%s\n' "$line"
            return 0
        fi
        [ $(($(date +%s) - start)) -lt "$TN_WAIT_GRACE" ] || return 0
        sleep "$TN_WAIT_POLL"
    done
}

[ $# -eq 1 ] || { printf 'usage: %s TAG\n' "$0" >&2; exit 2; }
[ -f "$CONF" ] || die 2 "$CONF: no such file"
# shellcheck source=../release.conf
. "$CONF"
TAG=$1
[[ "$TAG" =~ $TAG_RE ]] || die 2 "$TAG is not a release tag"

REPO=${RELEASE_REPO:-}
if [ -z "$REPO" ] && [ "${GITHUB_ACTIONS:-}" = true ] && [ -n "${GITHUB_REPOSITORY:-}" ]; then REPO=$GITHUB_REPOSITORY; fi
[ -n "$REPO" ] || REPO=$DEFAULT_REPO
[[ "$REPO" =~ $REPO_RE ]] || die 2 "RELEASE_REPO must be owner/repo, not $REPO"

case "${RELEASE_DRY_RUN:-}" in
    '') ;;
    1)
        info "dry run: not watching verify-release of $TAG"
        exit 0
        ;;
    *) die 2 "RELEASE_DRY_RUN must be 1 or unset" ;;
esac

if ! tn_wait_enabled; then
    info "TN_P2P_ALLOW_WAIT=0: not watching verify-release of $TAG"
    manual
    exit 0
fi

command -v gh >/dev/null 2>&1 || die 2 "gh is not installed: it finds and watches the verify-release run"

# the run on `release: published`, with the tag as its branch; T0 is taken before the first
# look, so a run the dispatch below creates is after it however the clocks differ, and the
# ISO 8601 UTC strings GitHub gives compare as text
t0=$(date -u +%Y-%m-%dT%H:%M:%SZ)
line=$(poll release '.headBranch == "'"$TAG"'"') || exit
if [ -z "$line" ]; then
    info "no verify-release run for $TAG within ${TN_WAIT_GRACE}s (a publish made with a token starts none): dispatching verify"
    gh_run workflow run "$TN_REBUILD_WORKFLOW" --repo "$REPO" --ref main -f tag="$TAG" -f mode=verify >&2 || exit
    line=$(poll workflow_dispatch '.headBranch == "main" and .createdAt >= "'"$t0"'"') || exit
    [ -n "$line" ] ||
        die 3 "dispatched verify for $TAG but GitHub shows no run within ${TN_WAIT_GRACE}s: see the Actions page"
fi
read -r id state conclusion url <<RUN
$line
RUN

# the watch exits nonzero for a red run, so the state is read again afterwards
watched=0
while [ "$state" != completed ]; do
    [ "$watched" -lt 3 ] ||
        die 3 "verify-release run $id of $TAG did not finish after 3 watches: see $url"
    info "verify-release run $id of $TAG is $state: watching it"
    gh run watch "$id" --repo "$REPO" --exit-status >&2 || true
    watched=$((watched + 1))
    line=$(gh_run run view "$id" --repo "$REPO" --json status,conclusion,url --jq '"\(.status) \(.conclusion) \(.url)"') || exit
    read -r state conclusion url <<RUN
$line
RUN
done

if [ "$conclusion" = success ]; then
    printf 'verify-release of %s is green: %s\n' "$TAG" "$url"
    exit 0
fi
printf 'error: verify-release of %s concluded %s: %s\n' "$TAG" "$conclusion" "$url" >&2
manual
exit 1
