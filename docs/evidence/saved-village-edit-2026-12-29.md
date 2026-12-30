# A saved HouseA edit in a separate village run

## Question

Does the ordinary village game show a HouseA placement that is saved in `village.json`?
Is the result the same when the Editor saves it and when an agent writes it as text?

## Result

Yes. Both ways gave the same file, the same `scene` and the same pixels in four screenshots.

The edit is position (0.5, 0, 0), a turn of 15 degrees about Y, and scale 1.125.
The check made it once with the Editor's tools and Save, and once as text with no Editor running.
Each edit changed one line of `village.json`. `house_a.json` stayed the same, byte for byte.

Against an unedited run:

- The nested house and its ten windows moved, turned and grew by the edit. The chimney smoke moved to the new chimney top.
- No other Node in the ready scene changed.
- Enter selected HouseA, and the outline followed the house at its new place.

### The walls

The player started in the walk view, jogged up the lane with W, turned left and jogged at HouseA for 600 steps.
Only the new wall crosses the line at z 4.987. Only the old wall crosses the line at z -1.785.

| Line | Run | The host's ray hits HouseA at x | The walk stops at x |
| --- | --- | ---: | ---: |
| z 4.987 | Unedited | no hit | -17.000, not stopped |
| z 4.987 | Edited, both ways | -3.288 | -2.975 |
| z -1.785 | Unedited | -4.400 | -4.080 |
| z -1.785 | Edited, both ways | no hit | -17.000, not stopped |

The ray tests the host's Collider. The walk tests the game's own boxes, which keep the player 0.3 from a wall.
Both use the saved placement.

### What does not move

The barrels and the crates beside HouseA belong to `prefab/village_static`, not to the HouseA Group. They stay in place.

In this run the two wall lanterns with their lights and the ivy stayed too.
They are now in `prefab/house_a` and move with the house. `saved_edit.roc` checks it.

With HouseA in its old place, the village looks the same after that change.
Seven 960 by 540 screenshots of each build were compared on 2026-12-30.
Four views had no changed pixel. The square view had two changed pixels, each by 1 of 255, with the lamps on and off.
The seventh has HouseA selected. It changed because the outline no longer goes around the lanterns and the ivy, which are in the Group now.

## Machine and commit

Apple M5 (Mac17,2), macOS 27.2.1, Metal. Commit `046cf20`.
The game ran at 960 by 540 pixels, and the Editor at 1440 by 900 logical pixels.

## Command

```sh
roc scripts/build.roc game village
ROCCO_SHDC="$PWD/build/shader-tools/sokol-shdc" roc scripts/build.roc game editor
roc examples/village/checks/saved_edit.roc docs/evidence/raw/saved-village-edit
```

The run took 7 minutes 19 seconds and exited with 0.
It wrote [the summary](saved-village-edit-2026-12-29.json) and the screenshots of each run.
The check works on copies of the Prefab files and gives them to each program with `ROCCO_ASSETS`.
