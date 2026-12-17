# Far ground Image load review

Question: Does a World's Load retain its Far ground Image without a separate Image Load?

Result: Yes, after this fix. The synchronous `pack_load` path previously built Far ground before loading its Image.
The queued `pack_request` path already requested the Image before building the World.
The fix resolves the Image through the shared asset loader before retaining its reference.
The loader preserves failed-fetch and prepared-upload rules.
Nested Worlds still expand as plain Prefabs, without Far ground.

Machine: Darwin arm64. Toolchains: Odin `dev-2026-11:9a6991685`, Roc `0.1.0-RC2`.
Base commit: `75e0308479cf8bdd9ebd6c3c3793132b521192f3`.
The commit containing this report contains the checked changes.

## Regression

The extended lifetime test failed before the fix because synchronous `pack_load` did not load `image/ground`.
The same test passed after the fix for synchronous and queued Loads.
Both paths retain the Image until the last Pack releases it.
The browser-fetch test confirms that the queued Load waits for the Image fetch.
It also confirms that World unload releases the Image.
These tests use fake GPU and browser boundaries with real asset files.
They do not run a browser GPU.

## Commands and results

All compiler commands use `sh scripts/toolchain.sh run`.

- `odin test engine -vet -strict-style -define:ODIN_TEST_NAMES=test_far_ground_world_holds_its_image_until_unload`: one failure before the fix.
- `odin test engine -vet -strict-style -define:ODIN_TEST_NAMES=test_far_ground_world_holds_its_image_until_unload,test_far_ground_waits_for_the_browser_image_fetch`: two tests passed.
- `odin test engine -vet -strict-style`: 1,108 tests passed.
- `roc scripts/tools.roc roc-lint`: passed.
- `roc scripts/tools.roc pre-push`: passed, including native and web checks.
- `git diff --check`: passed.

Raw logs are in the ignored `docs/evidence/raw/far-ground-review-*.log` files.
Existing compiler warnings remain in unrelated tests.
