#!/usr/bin/env bash
# The SHA256SUMS sha256 that the build step prints last, kept in a file for the sign step.
#
# release/release.sh build ends with `SHA256SUMS sha256: <hex>` on stdout, and release.sh sign
# asks for that value at a prompt unless RELEASE_SUMS_SHA256 holds it, so the maintainer would
# carry 64 hex characters from one command to the next by hand. This script keeps the line
# instead: make release-build runs the build through `keep`, which mirrors the build's output
# and writes the hex of the last such line to the file, and make release-sign runs the sign
# through `with`, which sets RELEASE_SUMS_SHA256 from the file unless the variable is set
# already. make release-build-remote (etc/release-remote.sh) runs its ssh session through
# `keep` too, so the file lands on the laptop, where sign runs.
#
# The file is ARTIFACT_ROOT/<TAG>.sums-sha256 under the repository root, with ARTIFACT_ROOT
# from release.conf (target/release-artifacts): beside the directory ARTIFACT_ROOT/<TAG>/,
# which sign empties, not inside it, and beside the <TAG>.notes.md release.sh writes there.
# The hex travels as it did, from the build's stdout to the terminal, so what is trusted does
# not change: release.sh still compares the value with the draft's SHA256SUMS and stops on a
# mismatch.
#
#   etc/release-sums.sh path TAG             print the file's path
#   etc/release-sums.sh keep TAG COMMAND...  remove the file, run COMMAND with its stdout
#                                            mirrored, then write the hex of the last
#                                            `SHA256SUMS sha256:` line it printed to the file;
#                                            exits with COMMAND's code, and a COMMAND that ends
#                                            0 without the line is a warning, not a failure
#   etc/release-sums.sh with TAG COMMAND...  run COMMAND with RELEASE_SUMS_SHA256 set from the
#                                            file, unless the variable is set already or there
#                                            is no file (COMMAND then runs as it is, and
#                                            release.sh asks at its prompt)
#
# The plain targets run on the laptop, which may be a Mac whose bash is 3.2, so like release.sh
# this script stays bash 3.2 portable. Everything it prints itself goes to stderr: stdout
# carries the path of `path` and COMMAND's own output.
# Exit codes: 0 ok; 2 usage, a TAG that is no name for the file, a file that holds no sha256
# or a file that cannot be written; otherwise COMMAND's own code.

set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
# a tag is a file name here: letters, digits and _.+- alone, not starting with . + or -
TAG_CHARS='^[A-Za-z0-9_][A-Za-z0-9_.+-]*$'
HEX64='^[0-9a-f]{64}$'

die() {
    local rc=$1
    shift
    printf 'error: %s\n' "$*" >&2
    exit "$rc"
}

info() { printf '%s\n' "$*" >&2; }

usage() {
    local me=${0##*/}
    info "usage: $me path TAG"
    info "       $me keep TAG COMMAND..."
    info "       $me with TAG COMMAND..."
    exit 2
}

# ARTIFACT_ROOT of release.conf, read as release.sh reads it, in a subshell of its own
artifact_root() {
    local root
    root=$(cd "$ROOT" && . ./release.conf >/dev/null 2>&1 && printf '%s\n' "${ARTIFACT_ROOT:-}") || root=
    [ -n "$root" ] || die 2 "release.conf in $ROOT sets no ARTIFACT_ROOT"
    printf '%s\n' "$root"
}

sums_file() {
    local tag=$1
    [[ $tag =~ $TAG_CHARS ]] ||
        die 2 "TAG=$tag is no name for the file: letters, digits and _.+- alone, not starting with . + or -"
    printf '%s/%s/%s.sums-sha256\n' "$ROOT" "$(artifact_root)" "$tag"
}

cmd_keep() {
    local tag=$1 file out rc=0 hex
    shift
    file=$(sums_file "$tag")
    out=$(mktemp "${TMPDIR:-/tmp}/tn-release-sums.XXXXXX") || die 2 "mktemp failed"
    # an old file would pass for this run's; a run that prints no line leaves none
    rm -f "$file"
    # the command's stdout reaches the terminal through tee and stays in the copy; the exit
    # code is the command's (pipefail), tee's own failure aside
    "$@" | tee "$out" || rc=$?
    if [ "$rc" != 0 ]; then
        rm -f "$out"
        exit "$rc"
    fi
    # the last such line, less the CR of a pty's line ending, in lower case as release.sh
    # compares it
    hex=$(awk '{ sub(/\r$/, "") } /^SHA256SUMS sha256: / { h = $3 } END { if (h != "") print tolower(h) }' "$out")
    rm -f "$out"
    if ! [[ $hex =~ $HEX64 ]]; then
        info "warning: the build printed no SHA256SUMS sha256: line to keep; release-sign asks for the value at its prompt"
        exit 0
    fi
    mkdir -p "$(dirname "$file")" || die 2 "cannot create $(dirname "$file")"
    printf '%s\n' "$hex" >"$file" || die 2 "cannot write $file"
    info "SHA256SUMS sha256 kept in ${file#"$ROOT/"} for release-sign"
}

cmd_with() {
    local tag=$1 file hex
    shift
    file=$(sums_file "$tag")
    if [ -n "${RELEASE_SUMS_SHA256:-}" ]; then
        exec "$@"
    fi
    if [ ! -f "$file" ]; then
        info "no ${file#"$ROOT/"} here (the build step ran elsewhere, or kept no line) and RELEASE_SUMS_SHA256 is not set: release.sh asks for the SHA256SUMS sha256 at its prompt"
        exec "$@"
    fi
    hex=$(awk 'NR == 1 { sub(/\r$/, ""); print tolower($0) }' "$file") || hex=
    [[ $hex =~ $HEX64 ]] ||
        die 2 "${file#"$ROOT/"} holds no SHA256SUMS sha256 (64 hex characters): remove it, or set RELEASE_SUMS_SHA256 to the value the build step printed"
    info "SHA256SUMS sha256 from ${file#"$ROOT/"}: $hex"
    RELEASE_SUMS_SHA256=$hex exec "$@"
}

case "${1:-}" in
    path)
        [ $# -eq 2 ] || usage
        sums_file "$2"
        ;;
    keep)
        [ $# -ge 3 ] || usage
        cmd_keep "$2" "${@:3}"
        ;;
    with)
        [ $# -ge 3 ] || usage
        cmd_with "$2" "${@:3}"
        ;;
    *) usage ;;
esac
