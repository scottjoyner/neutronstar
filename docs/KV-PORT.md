# KV cache port: colibri HOT-RAM tier -> ds4

This captures the "personal KV cache work" to resume after the Strix-Halo
benchmarks. It is the design for adding colibri's verified HOT-RAM KV idea into
the ds4 engine. **Key discovery from reading the code:** ds4 *already*
implements the prefill-skip at the **disk** layer — the HOT-RAM port is just an
in-RAM mirror of that disk cache to skip even the file read.

## What ds4 already does (no change needed)
- `ds4_kvstore_try_load_text()` (`ds4_kvstore.c:1215`) computes `SHA1(prompt_text[:text_bytes])`,
  finds a matching checkpoint via `ds4_kvstore_find_text_prefix()`
  (`ds4_kvstore.c:1190`, scans `kc->entry` after `kv_cache_refresh`), and on hit
  calls `ds4_session_load_payload()` to load the KV tensors, then
  `ds4_kvstore_build_prompt_from_exact_prefix_and_text_suffix()` to tokenize
  only the text **suffix** (`ds4_kvstore.c:1287`). That is exactly colibri's
  `step()` prefill-skip — lossless, forward-only, no recompute.
- Store side: `ds4_kvstore_store_live_prefix_text()` (`ds4_kvstore.c:923`)
  stages the payload (`ds4_session_stage_payload` → `ds4_session_payload_file
  staged`) and writes `<sha>.kv` to `kc->dir`.
- Key is `SHA1` of the **rendered prompt text prefix** (see `ds4_kvstore.h:36`
  comment) — not tokens, so the RAM and disk layers can share one key.

## What to add: an in-RAM HOT tier
Mirror the disk cache in process memory so a repeated prefix skips the
`open`/`fread`/parse entirely (colibri's `kvhot_*` LRU map).

### 1. Struct (`ds4_kvstore.h`, ~line 67 `ds4_kvstore`)
Add to `ds4_kvstore`:
```c
typedef struct {
    uint8_t sha[41];          /* matches disk entry sha */
    uint8_t *payload;         /* copied KV payload bytes */
    uint64_t payload_bytes;
    uint32_t tokens;          /* for effective_prompt rebuild */
    uint32_t text_bytes;
    uint8_t quant_bits, model_id, ext_flags;
    uint64_t last_used;
} kv_hot_entry;

/* inside ds4_kvstore: */
kv_hot_entry *hot; int hot_len, hot_cap;
uint64_t hot_used_bytes; uint64_t hot_budget_bytes;
```
`hot_budget_bytes` from `KVHOT_GB` env (default 0.5, like colibri; raise to
~4 GB on HX 370 since RAM is plentiful and KV payloads are large).

### 2. Load short-circuit (`ds4_kvstore_try_load_text`, ~`ds4_kvstore.c:1229`)
After `ds4_kvstore_find_text_prefix` (or before it), also check the RAM map by
`sha`. On hit, reuse `ds4_session_load_snapshot()` — it wraps `ptr/len` in
`fmemopen` and calls `ds4_session_load_payload` internally (see `ds4.c:38209`),
so no file I/O and no new code path:
```c
int hot = kv_hot_find(kc, text_sha);          /* sha of prompt_text[:text_bytes] */
if (hot >= 0) {
    ds4_session_snapshot snap = { .ptr = kc->hot[hot].payload,
                                  .len = kc->hot[hot].payload_bytes };
    if (ds4_session_load_snapshot(session, &snap, err, err_len) == 0) {
        const ds4_tokens *loaded_tokens = ds4_session_tokens(session);
        if (loaded_tokens && loaded_tokens->len == (int)kc->hot[hot].tokens) {
            ds4_kvstore_build_prompt_from_exact_prefix_and_text_suffix(
                engine, loaded_tokens, prompt_text + text_bytes, effective_prompt);
            /* set result + return loaded (identical to the disk-hit path) */
        } else ds4_session_invalidate(session);
    }
}
/* else fall through to existing disk path */
```
This is the HOT-RAM prefill-skip: identical lossless semantics, just no disk I/O.
(`ds4_session_snapshot` and `ds4_session_load_snapshot` are declared in `ds4.h`.)

### 3. Store mirror (`ds4_kvstore_store_live_prefix_text`, after the file is renamed into place, ~`ds4_kvstore.c:1107`)
`ds4_session_payload_file` (ds4.h:147) is **only** `{ char *path; uint64_t bytes; }`
— the raw KV bytes are written to the `.kv` file by `ds4_session_write_staged_payload`,
not held in `staged`. So mirror by reading the payload region back from the
just-written file and copying it into the RAM map keyed by `sha`:
```c
/* off = DS4_KVSTORE_FIXED_HEADER + 4 + text_bytes;  len = payload_bytes */
uint8_t *buf = kv_xmalloc(payload_bytes);
FILE *rf = fopen(path, "rb");
fseeko(rf, (off_t)off, SEEK_SET);
fread(buf, 1, payload_bytes, rf);
fclose(rf);
kv_hot_insert(kc, sha, buf, payload_bytes, tokens, text_bytes, quant_bits, model_id, ext_flags);
```
(`kv_hot_insert` mallocs the entry, copies `buf`, and LRU-evicts by
`hot_budget_bytes` like `ds4_kvstore_evict`.) The read-back is a few MB and only
happens on store, so it is cheap versus the disk write it accompanies.

### 4. Lifecycle
- `ds4_kvstore_open`: init hot map, read `KVHOT_GB`.
- `ds4_kvstore_close` / `ds4_kvstore_clear`: free `hot[].payload` + array.

## Why it matters on this hardware
ds4 streams routed MoE experts from SSD per token; the expensive part is
re-prefilling the **static prefix** (system prompt + tool schema) identical
across most requests. A RAM-resident HOT tier serves it with zero disk I/O on
both HX 370 and Strix Halo, cutting TTFT. On HX 370 (96 GB) a larger
`KVHOT_GB` is affordable since the ~80 GB model + runtime still leave headroom.

## Optional follow-on (colibri's normalization idea)
colibri's `kvdb_normalize_text()` normalizes whitespace/boilerplate before
hashing to raise hit rate. ds4 keys on exact rendered text, so two prompts that
differ only in spacing miss. A normalized-text SHA1 variant (stored alongside
the exact key) would lift hit rate — secondary optimization, do after the
mirror works.

## Status: fully specified (resolved during prep)
- Raw payload bytes: `ds4_session_payload_file` is only `{char *path; uint64_t bytes}`
  (ds4.h:147); the bytes live in the `.kv` file, so the store mirror reads the
  payload region back (offset `DS4_KVSTORE_FIXED_HEADER + 4 + text_bytes`,
  length `payload_bytes`). No struct change needed for the bytes themselves.
- RAM load path: use `ds4_session_load_snapshot()` (ds4.c:38209), which wraps
  `ptr/len` in `fmemopen` and calls `ds4_session_load_payload` — `fmemopen` is
  already used by the snapshot path, so it is available; do **not** hand-roll it.
- Struct to add: `kv_hot_entry` (+ `hot`/`hot_len`/`hot_cap`/`hot_used_bytes`/
  `hot_budget_bytes` in `ds4_kvstore`) as in §1. `hot_budget_bytes` from `KVHOT_GB`
  (default 0.5; raise to ~4 GB on HX 370 since RAM is plentiful).
- Benchmark: compare tok/s + TTFT with/without the HOT tier on HX 370 vs Strix
  Halo using `bench-strix-halo.sh`, and colibri `glm neutronstar bench`.

The port is now a near-mechanical edit to `ds4_kvstore.c` / `ds4_kvstore.h`; it
can be implemented and compiled once ROCm is installed on the target APU.
