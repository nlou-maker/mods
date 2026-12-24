# Switchboard

A board of big buttons on your tablet that controls your MacBook. Tap a tile to:

- **Open or switch to an app** (shown with its real icon)
- **Run a Shortcut** from the Shortcuts app
- **Open a link**, either a website or an app link like `notion://`
- **Use a Mac control**: volume up/down, mute, Mission Control, sleep display

The same board works in a browser on the Mac, so you can set it up from either device. Changes show on the other screen within a few seconds.

## Start it on the Mac

1. Double-click **Start Switchboard.command**. A Terminal window opens and shows two web addresses and a 6-digit pairing code. Keep that window open while you use it.
   - If macOS asks whether Python may accept incoming network connections, click **Allow**.
2. To view the board on the Mac, open <http://localhost:8484>.

### Run it in the background (no Terminal window)

Double-click **Run in background.command**. Switchboard starts right away, keeps running after you close the window, and starts on its own each time you log in. macOS may show a "Background Items Added" notice; that's expected.

- The pairing code is no longer in a Terminal window. Find it on the Mac at <http://localhost:8484> → **Connect tablet**.
- To turn it off, double-click **Stop background.command**.
- Background mode runs from this folder. If you move or delete the folder, double-click **Run in background.command** again from its new location (or **Stop background.command** first).
- Problems? Check `data/switchboard.log`.

## Connect a tablet (iPad or Android)

1. Put the tablet on the same Wi‑Fi as the Mac.
2. In the tablet's browser, open the address from the Terminal window (or from **Connect tablet** on the Mac's board), for example `http://192.168.1.20:8484`.
3. Type the 6-digit code. You only do this once per tablet.
4. Optional: tap **Share → Add to Home Screen** (iPad) or **⋮ → Add to Home screen** (Android). Switchboard then opens full screen, like an app.

## Customize

Tap **Edit** on either device:

- Tap a tile to change its type, label, emoji, color, page or position, or to delete it.
- Tap **+** to add a tile. Tap **+** in the page tabs to add a page.
- Tap the current page tab to rename or delete the page.
- **S / M / L** sets the tile size.

Swipe left or right on the tablet to change pages.

## Good to know

- Downloaded this folder from GitHub and double-clicking a `.command` file says you don't have permission? In Terminal, `cd` into this folder and run `chmod +x *.command` once.
- The first time a tile runs a Mac control or a Shortcut, macOS may ask for permission. Allow it once.
- Only paired devices can use the board. To unpair every tablet, quit Switchboard and delete `data/devices.json`. To start over with the default board, delete `data/board.json`.
- After 5 wrong pairing codes, Switchboard switches to a new code and shows it in the Terminal window.
- The board is stored in `data/board.json` on the Mac.
- Use a different port: `SWITCHBOARD_PORT=9000 python3 server.py`.
- Self-check (opens nothing): `python3 test_server.py`.
