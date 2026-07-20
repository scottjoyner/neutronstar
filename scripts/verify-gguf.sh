#!/usr/bin/env bash
# Integrity check for a downloaded GGUF: verify the 'GGUF' magic and report size.
# Use this on the big NAS downloads (DeepSeek/Hy3/GLM) once a .part finishes and
# is renamed to .gguf, to catch truncated/corrupted transfers before loading.
set -e
F="${1:?usage: verify-gguf.sh <file.gguf>}"
[ -f "$F" ] || { echo "missing: $F"; exit 1; }
magic=$(head -c 4 "$F")
if [ "$magic" != "GGUF" ]; then
  echo "FAIL: bad magic '$magic' (corrupt or still partial)"; exit 1
fi
size=$(stat -c %s "$F")
echo "OK: GGUF magic present, size=$(numfmt --to=iec "$size" 2>/dev/null || echo "$size bytes")"
