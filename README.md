# bw

minimal black & white da hood script. no name, no icons, smooth animations.

## load

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/policy4544-coder/bw/main/bw.lua"))()
```

## controls

- **RightShift** — toggle menu
- **End** — unload everything

## tabs

lock · anti lock · anti aimview · silent aim · aimview · hitbox · esp — each with many tweaks.

## notes

- runs on most executors (tested target: Potassium / Xeno).
- **silent aim is server-sided and inert until configured** — it fires da hood's gun
  damage remote at the locked target (no metamethod hooks). because that remote is
  obfuscated and changes per build, you must paste it into the `SILENT REMOTE CONFIG`
  block near the top of `bw.lua`. use the **[dump remotes]** button in the silent tab
  to list every remote, capture one real shot with your executor's remote spy, then
  fill in `GUN_FIRE`. everything else works without this.
- **MB4 / MB5 side-button binds** need `bw_mb_helper.py` running alongside (Luau can't
  read mouse side buttons directly). keyboard keys work with no helper.

no hooks. RBXScriptSignal / direct FireServer / property reads / Drawing only.
