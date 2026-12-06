#!/bin/bash
# Runs inside the dev image. Usage: smoke-inner.sh <arch>
set -u
arch=$1
B=/w/ondevicetranslate.koplugin/bin/$arch/slimt-server
M=/w/.models/en-uk
RUN=""; [ "$arch" = arm ] && RUN=qemu-arm
[ -x "$B" ] || { echo "FAIL: no binary $B"; exit 1; }
args=(--server --root "$M" --model model.enuk.intgemm.alphas.bin --vocabulary vocab.enuk.spm --shortlist lex.50.50.enuk.s2t.bin)
out=$(printf '%s\n' 'Hello world.' 'First line.\nSecond line.' 'Back\\slash test.' | $RUN "$B" "${args[@]}" 2>/tmp/smoke.err)
rc=$?
python3 - "$out" "$rc" <<'PY' || exit 1
import re, sys
out, rc = sys.argv[1], int(sys.argv[2])
lines = out.split("\n")
assert rc == 0, f"exit code {rc}"
assert lines[0] == "READY", f"first line {lines[0]!r}"
resp = lines[1:4]
assert len(resp) == 3, f"responses {resp!r}"
for r in resp:
    assert r.startswith("OK "), f"not OK: {r!r}"
    assert re.search("[А-Яа-яІіЇїЄєҐґ]", r), f"no Cyrillic: {r!r}"
print("OK responses:", *resp, sep="\n  ")
PY
err=$(printf 'x\n' | $RUN "$B" --server --root "$M" --model nope.bin --vocabulary vocab.enuk.spm --shortlist lex.50.50.enuk.s2t.bin 2>/dev/null | head -1)
case "$err" in ERR*) echo "OK error path: $err";; *) echo "FAIL: error path printed '$err'"; exit 1;; esac
echo "SMOKE PASS ($arch)"
