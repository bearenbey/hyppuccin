#!/usr/bin/env bash
# ./test checks hyppuccin after a change (tests/test.sh is its copy, kept with the
# checks). It builds what changed first (make test, quietly: what make
# printed shows only when it fails), then runs the checks: build/tests/runner, with
# the arguments given (./test --help says what they are).
set -uo pipefail

here=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)
ROOT=$here
[[ -f $ROOT/Makefile ]] || ROOT=$(cd "$here/.." && pwd)   # run as tests/test.sh

if ! out=$(make -s -j"$(nproc)" -C "$ROOT" test 2>&1); then
    . "$ROOT/tools/term.sh"
    printf '%s\n' "$out" >&2
    die "The project doesn't build: make test said why, above. Fix that, then run ./test again."
fi
exec "$ROOT/build/tests/runner" "$@"
