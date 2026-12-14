# Demo

![Two iPhones side by side: Sam opens a shared board and both see who is here, Sam ticks off a task and it moves to Done on Alex's phone, Alex assigns Sam a new task and Sam gets a push notification](media/demo.gif)

There is no TestFlight build (that needs a paid Apple Developer account), so this recording shows the app instead. Two iOS Simulators run side by side against the local API, signed in as two people who share one board.

| Scene | What you see | What happens underneath |
|---|---|---|
| 1 | Sam opens "Flat 4B"; "Here now" changes on both phones | Subscribing over the WebSocket adds Sam to the board's presence set in Redis, and a `presence.changed` event goes to everyone on the board |
| 2 | Sam ticks "Take the bins out"; it moves to Done on Alex's phone | `PATCH /boards/:id/tasks/:taskId` writes to Postgres, clears the cached task list, then publishes `task.updated` through Redis pub/sub to every API instance |
| 3 | Alex adds "Water the plants" and assigns it to Sam | `POST /boards/:id/tasks`; the new task appears on Sam's phone from the `task.created` event |
| 4 | Sam gets a notification: *Alex assigned you "Water the plants"* | The API sends an APNs payload, delivered here to the Simulator with `xcrun simctl push` (`PUSH_DRIVER=simulator`) |

Not in this recording: the paywall. Tapping + with 3 boards does open it (the app knows the limit from `GET /entitlements`, and the API would refuse a 4th board with 403 `board_limit_reached`), but StoreKit products load only when the app is run from Xcode with the scheme's `.storekit` file, not when it is installed with `simctl`. See [`docs/payments.md`](payments.md).

The full-resolution MP4 (about 24 seconds) isn't kept in git.

## Recording it again

You need Postgres and Redis running, Xcode with two iPhone simulators, `ffmpeg`, and Python with Pillow.

1. **Start the API with Simulator push**, pointed at the phone that should get the notification (with several simulators booted, `booted` is ambiguous):

   ```bash
   PUSH_DRIVER=simulator PUSH_SIMULATOR_DEVICE="iPhone 17" npm run dev:test
   ```

2. **Seed the demo data.** This creates Alex and Sam (`@example.com` addresses), gives Alex 3 boards (the free-plan limit) and puts Sam on "Flat 4B" with four tasks. It is safe to re-run and refuses any non-local API.

   ```bash
   DEMO_PASSWORD='<choose one>' node scripts/demo-seed.mjs
   ```

3. **Install the Debug app on both simulators** and sign in, Alex on one and Sam on the other (allow notifications on Sam's). Open "Flat 4B" on Alex's phone.

4. **Record both screens at once**, act out the scenes, then press Ctrl-C in each:

   ```bash
   xcrun simctl io "iPhone 17 Pro" recordVideo --codec=h264 --force alex.mp4
   ```

   ```bash
   xcrun simctl io "iPhone 17" recordVideo --codec=h264 --force sam.mp4
   ```

5. **Edit.** In the folder with the recordings, draw the labels and captions, then cut and join the scenes (update the scene times in `render.sh` to match your take):

   ```bash
   python3 /path/to/chore-board/scripts/demo/canvas.py
   ```

   ```bash
   bash /path/to/chore-board/scripts/demo/render.sh
   ```

   `render.sh` first re-times both videos to 30 fps. The Simulator only writes a frame when the screen changes, so without this the two phones drift out of sync when cut.
