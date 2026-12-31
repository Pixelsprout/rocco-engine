# basis_universal

Unmodified files of [BinomialLLC/basis_universal](https://github.com/BinomialLLC/basis_universal)
at commit `820d071034adb8615a818b4a9f7916667236d9d8`, under the Apache License 2.0 in `LICENSE`.
`NOTICE` is the upstream notice.

The host uses only its `bc7f` encoder, which turns the textures of a `.glb` file into BC7. See
[ADR 0085](../docs/adr/0085-the-host-imports-glb-textures-and-keeps-a-copy.md). This folder is a copy
and not a submodule, because the upstream repository takes 506 MB and the encoder needs only the
files of `transcoder/` that are here. `scripts/basisu/rocco_bc7.cpp` compiles them.

`roc scripts/tools.roc basisu-check` compares each file with the upstream commit above. Pre-push
runs it when a file here changes.

To update:

1. Replace the files here with the ones of the new commit. Do not edit them.
2. Write the new commit above.
3. Run `roc scripts/tools.roc basisu-check`.
4. Build the archive with the build-basisu script for your OS, then run `odin test engine`.
