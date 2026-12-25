# NYC Ride: start here

A 3D open-world cycling game set in real Manhattan. Godot 4.8 (standard build), GDScript, Mobile renderer. Players use Windows 10/11 with a GeForce MX450 (2 GB). The owner speaks Simplified Chinese: talk to them in Chinese, without jargon.

## Read in this order
1. This file.
2. `docs/status/*.md`: what works today, what is half done, traps, for each area. An area whose file is missing on your branch: `git show origin/<area>:docs/status/<area>.md`.
3. `docs/tasks/README.md` (when present): the task list. Take one task.
4. `docs/contract.md`: units, coordinates, folders, interfaces, budgets. It governs.
5. The section of `docs/brief.md` your task names. This is the owner's full requirement and outranks everything else.
6. When working on models or props: `docs/bike-rig.md`, `docs/world-asset-list.md`.

## Before you change anything
```
git fetch --all --prune
git log --oneline --graph --all -25
git branch -r --no-merged origin/main     # branches holding newer, unmerged work
```
`core`, `world` and `assets` are the area branches. If one is ahead of `main` for your area, start from it, not from `main`. If someone else is still pushing to it, pick a task in another area.

## Hard rules
1. **Do not rewrite finished systems.** Extend or fix them. Read the area's status file and the existing code first.
2. **One change at a time.** One task per session, one topic per commit. Do not "clean up" on the side.
3. **Look at the result.** For anything visible, take screenshots and open them. Compiling is not proof.
4. **No placeholders, no fake features.** No grey boxes, no menu item that does nothing, no invented numbers.
5. **If a new piece is not good enough, leave it out** and write down why in the task file. Fewer good things beat many poor ones.
6. **Never make a check pass by weakening it.** Do not loosen a threshold, delete a test, or replace a reference image to get a pass.
7. **Never claim what you did not see.** Speed on a real MX450 and behaviour on real Windows can only be reported by someone who ran it there.
8. **Only legal assets.** CC0, CC BY or public domain, recorded before use (`tools/assets/README.md`). No map tiles, street photos, ripped models, real brand logos.
9. **Everything here is public forever.** No keys, tokens, personal data or machine paths. No file over 50 MB. Never force-push.
10. **Save often.** Commit and push at least every 30 minutes; unfinished work goes on a branch with `WIP` in the message. Update the area's status file in the same push.

`main` must always run. Merge into it only when the checks pass.

## Run it
Needs Godot 4.8 stable, standard build (not .NET), as `godot` on the PATH.
```
godot --headless --path game --import      # first time, and after adding files
godot --path game                          # play
```
Before `game/` exists on your branch, check out `core` for the game, `world` for the map or `assets` for models.

## When you stop
Push. Then make sure the status file says: what you finished, what is half done, the exact next step, and what you could not verify.
