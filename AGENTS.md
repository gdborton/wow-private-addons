# Auto Crafter

Standalone whitelist craft queue + vendor sell, plus the Electron data-link remote. No auction-house, disenchant, ledger, or pricing data.

## Addon (`addon/AutoCrafter/`)

Live path: `G:\World of Warcraft\_forever_\Interface\AddOns\AutoCrafter` (junction to this repo).

| File | Role |
|------|------|
| `Actions.lua` | Tabs (Queue / Crafting / Selling), craft + sell loop, `=` handler |
| `Remote.lua` | Pixel status strip and link button |

Open with `/ac` or `/autocrafter`.

- **Crafting** — open a profession once so recipes are scanned into `AutoCrafterDB.knownRecipes`, then whitelist what the auto loop may craft.
- **Selling** — whitelist bag items (and remembered entries) the auto loop may vendor.
- **Queue** — shows ready sell/craft steps. Press `=` (or the on-screen buttons) to run the next step.

Saved variables: `AutoCrafterDB` → `SavedVariables\AutoCrafter.lua`.

Frame / button names stay `VendorArb*` so the account macro does not change.

## Macro

Non-secure work:

```
/click VendorArbStepButton LeftButton
```

## Remote

`npm run remote` — app name stays `Vendor Arb Remote` (existing token folder). Watches `addon/AutoCrafter` and reloads on save. Debug snapshot reads `SavedVariables\AutoCrafter.lua`.

### Android companion

`android-remote/` — native app matching the in-game Queue (HERE/AFK, CRAFTING/IDLE, ETA, steps/progress). Foreground service for screen-off alerts. Pair by scanning the Vendor Arb Remote QR (link saved until cleared).

- Build: `npm run android:apk` → [`dist/AutoCrafterRemote-debug.apk`](dist/AutoCrafterRemote-debug.apk)
- Or phone web UI → **Install Android app** while remote is running
