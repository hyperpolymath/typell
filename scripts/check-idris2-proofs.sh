#!/usr/bin/env sh
# SPDX-License-Identifier: MPL-2.0
# Copyright (c) 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# check-idris2-proofs.sh — the proof gate for typell's Idris 2 ABI modules.
# Pattern imported from kategoria (scripts/check-idris2-proofs.sh there).
#
# HARD-FAIL DESIGN: exits non-zero when idris2 is missing. A proof gate
# that silently passes without its prover is not a gate.
#
# Modules are checked under a TYPELL/ABI/ directory layout matching their
# `module TYPELL.ABI.*` names (built in a temp dir; the repo keeps them
# at src/abi/).
#
# QUARANTINE: none at present. A module named in QUARANTINED is EXCLUDED
# from the pass-required set and reported loudly below. If it ever starts
# passing, this script says so — then move it into MODULES. (Layout.idr
# was quarantined until the template's current module replaced it.)

set -u

if ! command -v idris2 >/dev/null 2>&1; then
    echo "FATAL: idris2 not found on PATH - refusing to skip proof checking." >&2
    echo "Install Idris 2 (0.7.0/0.8.0 verified per PROOF-STATUS.adoc) and re-run." >&2
    exit 1
fi

echo "prover: $(idris2 --version)"

MODULES="Types Layout Foreign Soundness InferenceSoundness LevelMonotonicity"
QUARANTINED=""

WORK="${TMPDIR:-/tmp}/typell-proof-check.$$"
mkdir -p "$WORK/TYPELL/ABI"
cp src/abi/*.idr "$WORK/TYPELL/ABI/"
trap 'rm -rf "$WORK"' EXIT

# The exit code of `idris2 --check` is not enough: it is 0 on an import
# that does not exist (while printing `Error: ...`) and on a signature
# with no definition. A module passes only if the exit code is 0, no line
# starts with `Error`, and the REPL's `:m` answers "No holes". --total
# rejects a proof that calls itself (`bad = bad`) in a module without
# `%default total`; the scan below refuses `partial` and `covering`,
# which override it.
# Prints what idris2 said when the module does not pass.
check_module() (
    cd "$WORK" || exit 1
    if ! out=$(idris2 --total --check "TYPELL/ABI/$1.idr" 2>&1) ||
        printf '%s\n' "$out" | grep -q '^Error'; then
        printf '%s\n' "$out" | grep -A 11 '^Error' || printf '%s\n' "$out"
        exit 1
    fi
    holes=$(printf ':m\n:q\n' | idris2 --total --no-banner "TYPELL/ABI/$1.idr" 2>&1)
    if ! printf '%s\n' "$holes" | grep -q 'No holes'; then
        printf '%s\n' "$holes"
        exit 1
    fi
)

pass=0
fail=0

for m in $MODULES; do
    if out=$(check_module "$m"); then
        pass=$((pass+1))
        printf 'PASS %s\n' "$m"
    else
        fail=$((fail+1))
        printf 'FAIL %s\n' "$m"
        printf '%s\n' "$out" | head -24
    fi
done

for m in $QUARANTINED; do
    if check_module "$m" >/dev/null; then
        printf 'QUARANTINED %s: NOW PASSES — promote it into MODULES.\n' "$m"
    else
        printf 'QUARANTINED %s: still fails (expected; see PROOF-STATUS.adoc).\n' "$m"
    fi
done

# Axiom-smuggling scan on the pass-required modules. Strip `--` line
# comments and `|||` doc lines so prose ABOUT the constructs is fine.
smuggled=$(
    for m in $MODULES; do
        f="src/abi/$m.idr"
        [ -f "$f" ] || continue
        sed -e 's/--.*$//' -e '/^[[:space:]]*|||/d' "$f" \
            | grep -nE '(^|[^A-Za-z_])(postulate|believe_me|assert_total|partial|covering)([^A-Za-z_]|$)|%hint|\?[a-zA-Z_][a-zA-Z0-9_]*' \
            | sed "s|^|$f:|"
    done
)
if [ -n "$smuggled" ]; then
    echo "FATAL: axiom smuggling or holes detected outside comments:" >&2
    echo "$smuggled" >&2
    exit 1
fi

echo "proof-check: PASS=$pass FAIL=$fail (quarantined: $QUARANTINED)"
if [ "$fail" -ne 0 ] || [ "$pass" -eq 0 ]; then
    exit 1
fi
