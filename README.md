# GBMenu — Ground Branch mod menu

**Author: GHOSTMODS** · Version 1.0.4 · Game build 22612 (UE 4.27.2, UE4SS 4.0.0)

An in-game mod menu for **GROUND BRANCH**: eight tabs — Player / Weapons / AI /
Loadout / World / Game / Visuals / Info — built on UE4SS v4 and the shared
ModMenu UMG shell. Every cheat runs through dump-verified native calls, the
refresh loop is **always on** (menu open or closed — cheats and live readouts
keep working while you play), and every failure is logged to a crash-proof
evidence file instead of being guessed at.

## Features

- **8 tabs, 31 sections** — vitals/god-mode/speed/sway, firing modes/zeroing/
  magnification/inf ammo, AI freeze/morale/squads/world multipliers, a
  404-item kit browser with one-click kit apply, gravity/time-of-day/camera,
  a cheats & commands box, image quality/HUD/input feel, and a live
  status/self-check tab.
- **No scan buttons** — dropdowns populate themselves, and loadouts, the
  equipped weapon and ammo counts are detected in the background.
- **Always-on refresh** — the 1s loop runs with the menu closed, so toggled
  cheats never die when you close the menu, and the equipped-weapon/ammo
  lines stay live.
- **Crash-proof logging** — every diagnostic line is mirrored to
  `GBMenu_evidence.log`, which survives crashes and exits (truncated fresh
  at each launch).
- **Hotkeys** — Insert/Delete toggle the menu; `gbmenu` in the console;
  `gbdiag` forces the diagnostic probe; Ctrl+R hot-reloads the scripts.

## Requirements

- GROUND BRANCH 1.1.0 (build 22612) on Windows, UE 4.27.
- Nothing else — UE4SS v4 and the ModMenu shell are inside the pack.

## Install — drag & drop pack (recommended)

1. Download **`GBMenu_UE4SS_v1.0.4.zip`** (repo root, or the Releases page).
2. Extract it INTO `<Your game folder>\GroundBranch\Binaries\Win64\` —
   the folder containing `GroundBranch-Win64-Shipping.exe`. Merge/overwrite
   when asked. The game folder can be named anything; the mod finds the game
   root at runtime, so renames and moves never break the item catalog.
3. Launch the game and press **Insert** (or **Delete**) — or run `gbmenu`.

Layout after extraction (inside `Win64\`):

```
dwmapi.dll              <- UE4SS proxy loader (sits next to the exe)
ue4ss\
  UE4SS.dll             <- the loader itself
  UE4SS-settings.ini    <- loader settings (relative paths only)
  Mods\
    mods.txt            <- enables GBMenu (GBMenu : 1)
    shared\             <- ModMenu UMG shell + UEHelpers
    GBMenu\             <- this mod (Scripts\ + README.md)
```

## Install — over an existing UE4SS

You only need two things from the pack:

1. Copy `ue4ss\Mods\GBMenu\` into your existing `Mods\`.
2. Copy `ue4ss\Mods\shared\` into your existing `Mods\` (ModMenu + UEHelpers).
3. Add the line `GBMenu : 1` to `ue4ss\Mods\mods.txt`.

## Controls

| Input | Action |
|---|---|
| Insert / Delete | toggle the menu |
| `gbmenu` | console command equivalent |
| `gbdiag` | force the diagnostic probe |
| Ctrl+R | hot-reload the mod in-process |

## Tabs at a glance

| Tab | Sections |
|---|---|
| Player | Vitals · Stamina & arms · Sway & stability · Movement · Drowning & fall · Stance & NVG |
| Weapons | Firing · Optics · Ballistics & sound |
| AI | Freeze & control · Morale & alertness · Aim & reaction · Squads · World AI settings |
| Loadout | Kit files · Inventory · Spawn item |
| World | Gravity · Time & weather · Light scaling · Camera · World misc |
| Game | Round & flow · Stats · Cheats & commands |
| Visuals | Image quality · HUD & info · Input feel · Optics & audio |
| Info | Status · Version & updates |

## Config & logs

- **Config** — `%LOCALAPPDATA%\GroundBranch\Saved\Config\WindowsNoEditor\GBMenu.ini`
  (written by the game itself; survives game updates and folder moves),
  mirrored to `GBMenu_backup.ini` next to the exe. Both optional — defaults
  are baked in.
- **Evidence log** — `ue4ss\Mods\GBMenu\GBMenu_evidence.log`: append-mirror
  of every diagnostic line; survives crashes and exits.
- **UE4SS.log** — the engine console log; look for `[GBMenu]` lines.

## Troubleshooting

- **Menu doesn't open** — check `mods.txt` has `GBMenu : 1` and UE4SS.log
  shows `Starting Lua mod 'GBMenu'`.
- **A tab is empty** — its feature module logged an error right after that
  line; paste it into a bug report.
- **Stale behaviour after edits** — Ctrl+R (or restart the game).
- **Config weird** — delete `GBMenu.ini` + `GBMenu_backup.ini`.

## Credits

- UE4SS v4 — the scripting framework
- mattdavida/ue4ss-ModMenu — the UMG menu shell
- GHOSTMODS — this mod
