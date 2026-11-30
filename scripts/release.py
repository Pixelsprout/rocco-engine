# Stays Python: library for an excepted importer (scripts/README.md).
"""The names that the tour scripts import from the release code.

`roc scripts/tools.roc release` is the command line, in scripts/Release.roc.
Delete this file when the tour scripts port to Roc.
"""

DOCS_BUNDLES = ["platform", "linalg", "mesh", "ui", "camera", "collide", "controller"]


def parse_urls(pairs):
    urls = {}
    for pair in pairs:
        name, sep, url = pair.partition("=")
        if not sep or not name or not url:
            raise SystemExit(f"--url takes name=url, not {pair}")
        urls[name] = url
    return urls
