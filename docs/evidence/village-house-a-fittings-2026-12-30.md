# The village with HouseA's lanterns and ivy in its Group

## Question

`prefab/house_a` now holds HouseA's two wall lanterns, their Lights and its ivy. Before, they were in `prefab/village_static`.
Does the village still look the same while HouseA is in its old place?

## Result

Yes, but for two pixels in one view. Seven screenshots of each build were compared, pixel by pixel.

| Screenshot | Changed pixels | Largest change |
| --- | ---: | ---: |
| `hero` | 0 | 0 |
| `square` | 2 | 1 of 255 |
| `square-dark`, the lamps off | 2 | 1 of 255 |
| `house` | 0 | 0 |
| `house-dark`, the lamps off | 0 | 0 |
| `house-nocast`, the plants cast no shadow | 0 | 0 |
| `house-selected` | 233,282 | 246 of 255 |

The cause of the two pixels was not found.

`house-selected` has HouseA selected. It changed because the lanterns and the ivy are in the Group now, so the outline goes around the house with them and not between them and the house.

A saved move of HouseA now moves the lanterns, the Lights and the ivy. `saved_edit.roc` checks it.
The [run of 2026-12-29](saved-village-edit-2026-12-29.md) is from before this change, so there they stayed in place.

## Machine and commits

Apple M5 (Mac17,2), macOS 27.2, Metal. The game ran at 960 by 540 pixels.
No commit was written down with the screenshots, so these come from the file times and the Git log.
Before: commit `121eba6`. After: the work that became commit `0e65662`, and again the merge `f212ad6`.
The two sets after the change have no pixel that differs.

## Command

Each build was made with `roc scripts/build.roc game village`. A script then drove it over the Bridge:

```sh
roc village_shots.roc shoot <folder> <assets folder>
roc village_shots.roc compare <folder before> <folder after>
```

The script is not in the repository. These are its steps, with the helpers of `examples/village/checks/village/Village.roc`:

1. Start the game with `--hosted-compat` and `ROCCO_ASSETS`, and wait until it is ready.
2. Send `hero` to the port `view`, go on for 240 steps and take `hero`.
3. Send `square` to `view` and take `square`. Send `lamps` to `lighting` and take `square-dark`. Send `lamps` again.
4. Send `walk` to `view`. Hold W and LeftShift for 565 steps, move the mouse by -392.6991 in x and take `house`.
5. Take `house-dark` with the lamps off. Send `casting` to `vegetation` and take `house-nocast`. Turn both back.
6. Tap Enter and take `house-selected`.

`compare` counts the pixels with `Driver.png_changed_pixels` of `scripts/lib`. The largest changes come from a second comparison of the same screenshots.
