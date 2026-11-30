/* Round 65 contract pins for two pure ds4_agent.c predicates.
 *
 * Offline, single-file, libc-only.  The three functions below are byte-identical
 * to their production bodies except for the stand-in type names in signatures.
 * verify_source_contract() re-reads ds4_agent.c and fails closed if the exact
 * production text no longer matches, so a silent copy drift cannot turn this
 * into a self-fulfilling test.
 *
 * Run from the repo root:
 *   cc -std=c99 -O0 -Wall -Wextra -Werror -o /tmp/opencode/r65-predicate-harness tests/r65_predicate_contract.c
 *   /tmp/opencode/r65-predicate-harness ds4_agent.c
 */
#include <stdbool.h>
#include <stdio.h>
#include <string.h>

/* Minimal mirrors of the production fields/constants these predicates read. */
#define AGENT_COMPACT_SOFT_PERCENT 85
#define AGENT_COMPACT_MIN_FREE_TOKENS 8192

typedef struct { int len; } ds4_tokens_min;
typedef struct { int ctx_size; } agent_gen_min;
typedef struct { agent_gen_min gen; } agent_config_min;
typedef struct { int ctx; } ds4_session_min;
typedef struct {
    ds4_session_min *session;
    agent_config_min *cfg;
    ds4_tokens_min transcript;
} agent_worker_min;

typedef enum {
    AGENT_DSML_SEARCH,
    AGENT_DSML_STRUCTURAL,
    AGENT_DSML_PARAM_VALUE,
    AGENT_DSML_DONE,
    AGENT_DSML_ERROR,
} agent_dsml_state_min;
typedef struct {
    agent_dsml_state_min state;
    bool param_close_prefix;
} agent_dsml_parser_min;
typedef struct {
    agent_dsml_parser_min *parser;
    int dsml_start_len;
    bool dsml_active;
} agent_stream_renderer_min;

static int ds4_session_ctx(ds4_session_min *s) { return s ? s->ctx : 0; }

/* --- verbatim production bodies (source-guarded below) ------------------- */
static int agent_worker_effective_ctx_size(const agent_worker_min *w) {
    int ctx = 0;
    if (w && w->session) ctx = ds4_session_ctx(w->session);
    if (ctx <= 0 && w && w->cfg) ctx = w->cfg->gen.ctx_size;
    return ctx;
}

static bool agent_worker_should_compact(agent_worker_min *w) {
    int ctx = agent_worker_effective_ctx_size(w);
    int used = w->transcript.len;
    if (ctx <= 0 || used <= 0) return false;
    if (used >= (ctx * AGENT_COMPACT_SOFT_PERCENT) / 100) return true;
    int free_threshold = AGENT_COMPACT_MIN_FREE_TOKENS;
    int proportional = ctx / 8;
    if (free_threshold > proportional) free_threshold = proportional;
    return ctx - used <= free_threshold;
}

static bool agent_stream_wants_greedy_sampling(const agent_stream_renderer_min *sr) {
    if (!sr || !sr->parser) return false;
    if (sr->parser->state == AGENT_DSML_ERROR ||
        sr->parser->state == AGENT_DSML_DONE)
        return false;

    /* A possible opening marker is being held back by the start detector.  A
     * single '<' is too common in prose/code to justify forcing argmax; after
     * the second byte, the buffered prefix still matching here is specifically
     * DSML-shaped ("<｜..." or the tolerated "<D..." typo). */
    if (sr->dsml_start_len > 1) return true;
    if (!sr->dsml_active) return false;

    if (sr->parser->state == AGENT_DSML_STRUCTURAL)
        return true;
    if (sr->parser->state != AGENT_DSML_PARAM_VALUE)
        return false;

    return sr->parser->param_close_prefix;
}

/* ------------------------------------------------------------------------- */
static const char *kExpected[] = {
    "static int agent_worker_effective_ctx_size(const agent_worker *w) {\n    int ctx = 0;\n    if (w && w->session) ctx = ds4_session_ctx(w->session);\n    if (ctx <= 0 && w && w->cfg) ctx = w->cfg->gen.ctx_size;\n    return ctx;\n}\n",
    "static bool agent_worker_should_compact(agent_worker *w) {\n    int ctx = agent_worker_effective_ctx_size(w);\n    int used = w->transcript.len;\n    if (ctx <= 0 || used <= 0) return false;\n    if (used >= (ctx * AGENT_COMPACT_SOFT_PERCENT) / 100) return true;\n    int free_threshold = AGENT_COMPACT_MIN_FREE_TOKENS;\n    int proportional = ctx / 8;\n    if (free_threshold > proportional) free_threshold = proportional;\n    return ctx - used <= free_threshold;\n}\n",
    "static bool agent_stream_wants_greedy_sampling(const agent_stream_renderer *sr) {\n    if (!sr || !sr->parser) return false;\n    if (sr->parser->state == AGENT_DSML_ERROR ||\n        sr->parser->state == AGENT_DSML_DONE)\n        return false;\n\n    /* A possible opening marker is being held back by the start detector.  A\n     * single '<' is too common in prose/code to justify forcing argmax; after\n     * the second byte, the buffered prefix still matching here is specifically\n     * DSML-shaped (\"<｜...\" or the tolerated \"<D...\" typo). */\n    if (sr->dsml_start_len > 1) return true;\n    if (!sr->dsml_active) return false;\n\n    if (sr->parser->state == AGENT_DSML_STRUCTURAL)\n        return true;\n    if (sr->parser->state != AGENT_DSML_PARAM_VALUE)\n        return false;\n\n    return sr->parser->param_close_prefix;\n}\n",
    "#define AGENT_COMPACT_SOFT_PERCENT 85\n",
    "#define AGENT_COMPACT_MIN_FREE_TOKENS 8192\n",
};

static int failures;
#define CHECK(expr) do {                                                      \
        if (!(expr)) {                                                        \
            fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #expr);    \
            failures++;                                                        \
        }                                                                      \
    } while (0)

static bool verify_source_contract(const char *path) {
    FILE *fp = fopen(path, "rb");
    if (!fp) {
        fprintf(stderr, "cannot open source: %s\n", path);
        return false;
    }
    static char buf[1 << 20]; /* ds4_agent.c is ~429 KiB */
    size_t n = fread(buf, 1, sizeof(buf) - 1, fp);
    fclose(fp);
    buf[n] = '\0';
    if (n == sizeof(buf) - 1) {
        fprintf(stderr, "source exceeds harness buffer\n");
        return false;
    }
    for (size_t i = 0; i < sizeof(kExpected) / sizeof(kExpected[0]); i++) {
        if (!strstr(buf, kExpected[i])) {
            fprintf(stderr, "SOURCE DRIFT: production text no longer contains:\n%s\n",
                    kExpected[i]);
            return false;
        }
    }
    return true;
}

/* agent_worker_should_compact: ctx from session else cfg; 85% soft limit;
 * free-token floor is capped at ctx/8 (which is always below the soft limit,
 * so the floor is characterization, not an independent trigger). */
static void test_should_compact(void) {
    ds4_session_min sess = {0};
    agent_config_min cfg = {0};
    agent_worker_min w = {0};
    w.session = &sess;

    w.transcript.len = 0;
    CHECK(!agent_worker_should_compact(&w));          /* no tokens */
    sess.ctx = 0; w.transcript.len = 100;
    CHECK(!agent_worker_should_compact(&w));          /* no context */
    sess.ctx = -1;
    CHECK(!agent_worker_should_compact(&w));          /* negative context */

    sess.ctx = 81920; w.transcript.len = 69632;       /* 85% exactly */
    CHECK(agent_worker_should_compact(&w));
    w.transcript.len = 69631;                         /* one below 85% */
    CHECK(!agent_worker_should_compact(&w));
    w.transcript.len = 73728;                         /* free == 8192 */
    CHECK(agent_worker_should_compact(&w));
    w.transcript.len = 73727;                         /* free == 8193: soft rule still governs */
    CHECK(agent_worker_should_compact(&w));

    sess.ctx = 65536; w.transcript.len = 55705;       /* 85% of 65536 */
    CHECK(agent_worker_should_compact(&w));
    w.transcript.len = 55704;
    CHECK(!agent_worker_should_compact(&w));

    w.session = NULL; w.cfg = &cfg;
    cfg.gen.ctx_size = 8192; w.transcript.len = 6963; /* cfg fallback, 85% */
    CHECK(agent_worker_should_compact(&w));
    w.transcript.len = 6962;
    CHECK(!agent_worker_should_compact(&w));

    w.session = &sess; sess.ctx = 81920;              /* session ctx beats cfg */
    cfg.gen.ctx_size = 1024; w.transcript.len = 100;
    CHECK(!agent_worker_should_compact(&w));
}

/* agent_stream_wants_greedy_sampling is derived only from parser state. */
static void test_wants_greedy_sampling(void) {
    agent_dsml_parser_min p = {0};
    agent_stream_renderer_min s = {0};
    s.parser = &p;

    CHECK(!agent_stream_wants_greedy_sampling(NULL));          /* null sr */
    s.parser = NULL;
    CHECK(!agent_stream_wants_greedy_sampling(&s));            /* null parser */
    s.parser = &p;

    p.state = AGENT_DSML_DONE; s.dsml_start_len = 4; s.dsml_active = true;
    CHECK(!agent_stream_wants_greedy_sampling(&s));            /* DONE wins */
    p.state = AGENT_DSML_ERROR;
    CHECK(!agent_stream_wants_greedy_sampling(&s));            /* ERROR wins */

    p.state = AGENT_DSML_SEARCH; s.dsml_active = true;
    s.dsml_start_len = 1;                                      /* single '<' */
    CHECK(!agent_stream_wants_greedy_sampling(&s));
    s.dsml_start_len = 2;
    CHECK(agent_stream_wants_greedy_sampling(&s));             /* buffered prefix */

    s.dsml_start_len = 0; s.dsml_active = false;
    CHECK(!agent_stream_wants_greedy_sampling(&s));            /* inactive */

    s.dsml_active = true; p.state = AGENT_DSML_STRUCTURAL;
    CHECK(agent_stream_wants_greedy_sampling(&s));             /* grammar bytes */
    s.dsml_active = false;
    CHECK(!agent_stream_wants_greedy_sampling(&s));            /* inactive wins */

    s.dsml_active = true; p.state = AGENT_DSML_PARAM_VALUE;
    p.param_close_prefix = true;
    CHECK(agent_stream_wants_greedy_sampling(&s));             /* closing tag */
    p.param_close_prefix = false;
    CHECK(!agent_stream_wants_greedy_sampling(&s));            /* value text */

    p.state = AGENT_DSML_SEARCH; p.param_close_prefix = true;
    CHECK(!agent_stream_wants_greedy_sampling(&s));            /* only PARAM_VALUE */
}

int main(int argc, char **argv) {
    const char *source = argc > 1 ? argv[1] : "ds4_agent.c";
    if (!verify_source_contract(source)) {
        fprintf(stderr, "r65 predicate harness: SOURCE GUARD FAILED\n");
        return 2;
    }
    test_should_compact();
    test_wants_greedy_sampling();
    if (failures) {
        fprintf(stderr, "r65 predicate harness: %d failure(s)\n", failures);
        return 1;
    }
    puts("r65 predicate harness: ok (source guard + 24 contract checks)");
    return 0;
}
