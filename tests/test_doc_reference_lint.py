#!/usr/bin/env python3
"""Hermetic regression guard for stale in-repo Markdown references.

Exercises only injected Markdown text against an injected set of known doc
paths. No network, no filesystem scan, no git, no third-party packages: this
runs anywhere python3 exists and catches the failure class fixed by commit
1a9c334 -- a doc pointing at misc/SIMPLIFIED_NO_CANONICALIZATION_MODEL.md,
which never existed.
"""

import re
import unittest

# Inline-code doc paths, e.g. `misc/RESPONSE_API.md`.
_INLINE_MD = re.compile(r"`([^`\n]+?\.md)`")
# Markdown links, e.g. [RUNBOOK](docs/RUNBOOK.md) or [API](misc/RESPONSE_API.md#x).
_LINK_MD = re.compile(r"\[[^\]\n]*\]\(([^)\s]+?\.md)(?:#[^)\s]*)?\)")


def extract_doc_refs(markdown_text):
    """Return the sorted set of in-repo .md paths referenced by *markdown_text*.

    External URLs and fragments are discarded. This is a pure function of its
    argument: nothing is read from disk or the network.
    """
    refs = set()
    for pattern in (_INLINE_MD, _LINK_MD):
        for match in pattern.finditer(markdown_text):
            raw = match.group(1).strip()
            if "://" in raw or raw.startswith(("http:", "https:", "mailto:")):
                continue
            path = raw.split("#", 1)[0].split("?", 1)[0]
            if path.startswith("./"):
                path = path[2:]
            if path:
                refs.add(path)
    return sorted(refs)


def broken_refs(markdown_text, known_paths):
    """Doc paths referenced by *markdown_text* absent from *known_paths*."""
    return [ref for ref in extract_doc_refs(markdown_text) if ref not in known_paths]


class DocReferenceLintTest(unittest.TestCase):
    # Deliberately injected, not discovered -- keeps the test hermetic.
    KNOWN = frozenset({
        "misc/RESPONSE_API.md",
        "misc/ANTHROPIC_LIVE_CONTINUATION.md",
        "docs/RUNBOOK.md",
    })

    def test_fixed_reference_is_live(self):
        text = "Core model (see `misc/RESPONSE_API.md`):"  # commit 1a9c334
        self.assertEqual(broken_refs(text, self.KNOWN), [])

    def test_old_broken_reference_is_detected(self):
        text = "From `misc/SIMPLIFIED_NO_CANONICALIZATION_MODEL.md`:"
        self.assertEqual(
            broken_refs(text, self.KNOWN),
            ["misc/SIMPLIFIED_NO_CANONICALIZATION_MODEL.md"],
        )

    def test_markdown_links_and_anchors(self):
        text = "[RUNBOOK](docs/RUNBOOK.md) and [API](misc/RESPONSE_API.md#protocol-model)"
        self.assertEqual(broken_refs(text, self.KNOWN), [])

    def test_broken_markdown_link(self):
        self.assertEqual(
            broken_refs("[ghost](docs/GHOST.md)", self.KNOWN),
            ["docs/GHOST.md"],
        )

    def test_ignores_external_urls_and_non_doc_code(self):
        text = "[upstream](https://example.com/README.md) and `ds4.c`"
        self.assertEqual(extract_doc_refs(text), [])

    def test_empty_text(self):
        self.assertEqual(extract_doc_refs(""), [])


if __name__ == "__main__":
    unittest.main()
