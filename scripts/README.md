# Scripts

The tools in `scripts/` are Roc. A new tool becomes a subcommand of `scripts/tools.roc`, and a build step becomes a module of `scripts/build.roc`. A script stays in Python, shell or another language only when one of the six rules below lets it.

These rules cover each executable program in `scripts/` that is not Roc: `.py`, `.sh`, `.cmd`, `.ps1` and `.mjs` files. Dockerfiles, C, Objective-C, assembly, `.def`, GLSL and JSON files are inputs, not scripts.

## The rules

Each rule has a test. Apply the test to the script. If no test passes, port the script to Roc.

1. **Bootstrap.** Test: the script installs or checks the pinned roc, or it must run on a machine with no roc. Only `toolchain.sh` passes. A script that calls `toolchain.sh run roc` has a roc, so it ports.
2. **Native build glue.** Test: the main job of the script is to run a C compiler or archiver (`cc`, `clang`, `cl`, `emcc`, `ar`, `lib`) with flags that copy an upstream build script. The `build-*.sh` scripts in `macos/` and `linux/`, the `.cmd` files in `windows/` and `web/build-host.sh` pass.
3. **Container entry.** Test: the script calls `docker`, or a Dockerfile or a `docker` command names it. `linux/check.sh`, `linux/in-container.sh` and `linux/web-shot.sh` pass. The rule covers only running the container. If the script has logic of its own, port that logic to `scripts/tools.roc`.
4. **Git hook stub.** Test: Git runs the file as a hook, and its body is one `exec` line after the PATH setup. The stub sets PATH from `toolchain.sh path` and runs a `scripts/tools.roc` subcommand. The hooks live in `.githooks/`, outside `scripts/`.
5. **Platform gap.** Test: the script needs a capability that an open subtask of the dex task "Upstream contributions: Roc and basic-cli gaps" (a824w1zm) records, and that subtask names this script. When the gap task closes, the script gets a port task.
6. **Library for an excepted importer.** Test: grep for `import <module>` or `from <module> import`. A Python module stays while a Python script that stays imports it. The commit that ports its last importer deletes the module. `bridge.py`, `bridge_check.py`, `roc_patches.py` and `release.py` are the current cases.

No other rule exists. A thin wrapper or an orchestration script ports to `scripts/tools.roc`. So does a Node script.

## Mark each exception

Give each excepted script a header line, after the shebang or `@echo off`, that names its language and its rule:

```sh
# Stays shell: native build glue (scripts/README.md).
```

A `.cmd` file writes the line with `rem`, and a Python file writes it as a `#` comment above the docstring. To list every exception, search for the path of this file:

```sh
grep -rl --exclude=README.md "scripts/README.md" scripts .githooks
```

When a script stops passing its test, remove the header line and port the script.
