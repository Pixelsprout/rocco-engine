# Far ground

Question: Does Far ground cover unloaded squares and meet the near mesh on native and WebGPU?

Result: Both screenshots show green Far ground around the grey near square, with no visible gap at their shared edge.
The near cube, middle sphere, and far cylinder remain visible.
The native screenshot is 800 by 600 pixels. The WebGPU screenshot is 960 by 453 pixels.

Machine: macOS arm64, Metal and windowed Chrome WebGPU.
Commit: `7e504ae`.

Commands:

```sh
sh scripts/toolchain.sh run roc scripts/build.roc host
sh scripts/toolchain.sh run roc scripts/build.roc game lod
sh scripts/toolchain.sh run roc scripts/tools.roc screenshot lod docs/evidence/raw/far-ground-native.png 60
sh scripts/toolchain.sh run roc scripts/build.roc web lod
sh scripts/toolchain.sh run roc scripts/tools.roc screenshot --web lod docs/evidence/raw/far-ground-web.png 60
```

Engine tests cover the cell rules, shared edges, normals, skirts, Image lifetime, shared reserve, and partial GPU cleanup.
Raw screenshots and test logs remain in `docs/evidence/raw/`.
