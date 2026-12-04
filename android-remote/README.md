# Auto Crafter Remote (Android)

Native companion for **Vendor Arb Remote**. Matches the in-game Queue: presence (HERE/AFK), activity (CRAFTING/IDLE), ETA, crafts left, and stepped craft/sell progress. Uses a foreground service so alerts still fire with the screen off.

## Pairing (no paste)

1. On the PC run `npm run remote`.
2. Install the APK (below).
3. In the app tap **Scan QR from PC** and point at the QR in Vendor Arb Remote.
4. The link is saved. Tap **Clear saved link** anytime to forget it.

## Install

- Built APK: [`../dist/AutoCrafterRemote-debug.apk`](../dist/AutoCrafterRemote-debug.apk)
- Or with remote running: open the phone web UI → **Install Android app**
- Or rebuild: `npm run android:apk`

Allow notifications + camera (for QR). Keep the quiet monitoring notification on for screen-off alerts.
