# KV cache port: colibri HOT-RAM tier -> ds4

This captures the "personal KV cache work" to resume after the Strix-Halo
benchmarks. It is the design for porting colibri's verified HOT-RAM KV idea
into the ds4 engine.

## What colibri already proved (in `c/glm.c`)
- A process-level **HOT RAM LRU map** keyed by the *normalized* prompt prefix
  (`kvdb_normalize_text`): `(prefix_hash -> KV tensor)`.
- On a full-sha match for the prefix, `step()` skips the forward pass for those
  tokens and **memcpys the cached KV into the new context** (lossless, forward
  only — no recompute).
- Verified by `KVDB_SELFTEST=1`: `PASS: HOT RAM served full prefill (P=19) in
  0.19ms (FORWARD COMPLETO SALTATO)`.
- `/health` exposes `kv_cache_hot`; `openai_server._stats` unit-tested (70 tests).

## Why it matters for ds4
ds4 streams routed MoE experts from SSD per token. The expensive part of a
turn is re-prefilling the **static prefix** (system prompt + tool schema +
conversation boilerplate) that is identical across most requests. A RAM-resident
HOT KV tier for that prefix avoids re-prefilling it every turn — directly
cutting time-to-first-token on the APU.

## Port target (this repo)
- `ds4_server.c` already has `kv_cache_restore_tool_memory_for_messages()` and
  a KV lifecycle; `ds4_kvstore.c` + `ds4_ssd.c` manage KV on the engine side.
- Add a process-level HOT KV map (normalized prefix -> KV tensor) in
  `ds4_kvstore.c`:
  1. On request, normalize the prompt prefix (strip whitespace/boilerplate like
     colibri's `kvdb_normalize_text`).
  2. Lookup prefix hash; on hit, skip prefill for those tokens and memcpy the
     cached KV forward (mirror `glm.c` `step()`).
  3. On miss, prefill as today and store the prefix KV (bounded LRU,
     `KVHOT_GB`-style cap sized for the APU's RAM).
- Keep it **lossless** (full-sha match only) — the colibri selftest is the
  reference behavior.

## Open questions (to settle when we resume)
- ds4's KV layout per expert/streaming shard vs colibri's single-tensor map.
- Whether the static prefix is stable enough across tool-call turns to hit
  often (colibri saw hits on identical system+tool-schema prefixes).
- Benchmark: compare tok/s + TTFT with/without the HOT tier on HX 370 (gfx1150)
  vs full Strix Halo (gfx1151) using `bench-strix-halo.sh`.
