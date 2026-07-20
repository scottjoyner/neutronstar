# Colibri fleet <-> NeutronStar (ds4-server) integration

`ds4-server` (built from this repo) is an OpenAI-compatible server that runs
GLM-5.2, Tencent Hy3, and DeepSeek V4/Flash on Strix-Halo-family APUs via the
ROCm MoE-expert-streaming engine. The colibri fleet can point its tiers at it
instead of (or alongside) the in-tree `glm.c` engine.

## Endpoint
- Listens on `:8000` by default (override with `PORT`).
- OpenAI-compatible: `/v1/chat/completions`, `/v1/responses`, `/v1/models`.
- Model aliases already wired in `ds4_server.c`:
  - `glm-5.2-chat` / `zai/glm-5.2-chat`  -> GLM-5.2
  - `deepseek-chat`                      -> DeepSeek V4 / Flash
  - (Hy3 is selectable by its GGUF; expose an alias when wiring)

## Fleet mapping (colibri `configs/colibri.toml`)
Replace the heavy GLM `[primary]` with ds4-server, keep the helper/harness
tiers pointed at it too. Example:

```toml
[primary]
endpoint = "http://localhost:8000/v1"
model    = "glm-5.2-chat"      # ds4-server alias
api_key  = "coli-local"

[helper]
endpoint = "http://localhost:8000/v1"
model    = "deepseek-chat"     # lighter/faster tier on the same engine

[tiny.coder]
endpoint = "http://localhost:8000/v1"
model    = "deepseek-chat"

[harness]
endpoint = "http://localhost:8000/v1"
model    = "glm-5.2-chat"
```

The `glm` fleet CLI (`glm health`, `glm route`, `glm proxy`) already speaks
OpenAI, so no code change is needed in colibri to repoint — only config.

## Notes
- ds4-server is the thing that actually loads the 200-434 GB GGUFs; colibri
  stays a thin router/proxy. This is the opposite of the current `glm.c`
  in-tree engine, which we keep for the HOT-RAM KV tier (see `docs/KV-PORT.md`).
- Arm with `COLI_LIVE=1`; `glm doctor` validates the endpoint is up before any
  live call.
