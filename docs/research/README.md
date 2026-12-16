# Research

Each note answers one question with outside evidence, on the date it gives.
A note decides nothing. A grilling and an ADR in `docs/adr/` decide.
The Status line at the top of each note says what happened next.

| Note | Question | Status |
| --- | --- | --- |
| [scaling.md](scaling.md) | What must change so that rocco runs more and bigger games? | Historical. The ADRs record each decision. |
| [lights.md](lights.md) | Is the 8-light cap too low, and how do other engines handle it? | Superseded by ADR 0033. |
| [cutout-shadows.md](cutout-shadows.md) | How do engines cast shadows from alpha-tested materials? | Implemented. See ADR 0027. |
| [godot-scene.md](godot-scene.md) | What does the Godot village reference contain? | Reference for `examples/village`. |
| [immersive-scene.md](immersive-scene.md) | What does rocco lack for the village scene? | Historical. `examples/village/SCOPE.md` holds the scope. |
| [texture-sharing.md](texture-sharing.md) | Should rocco share textures or build atlases first? | Sharing implemented. No atlas. |
| [basic-cli-coverage.md](basic-cli-coverage.md) | What can basic-cli and the pinned Roc do for the Python scripts? | Open. Rechecked on RC1 and basic-cli 0.28.1. Feeds the scripts map (dex `ja8rs881`). |
| [forest-tree-meshes.md](forest-tree-meshes.md) | Where can the forest example get 3 to 5 tree species with full and reduced meshes and a licence that allows a public repo? | Open. Feeds the Forest at distance map (dex `xh811y3s`). |

Add a new note here as `<topic>.md`, with a Date line and a Status line under the title.
