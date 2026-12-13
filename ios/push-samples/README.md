# Sample push notifications

Without a paid Apple Developer account the Simulator can't receive real APNs
pushes, so there are two stand-ins:

1. **From the backend (end to end).** Run the API with `PUSH_DRIVER=simulator`
   and log in on the Simulator. The app registers a `simulator-<uuid>` device. When
   someone else assigns you a task, the API runs `xcrun simctl push booted …` with
   the same payload APNs would get.
2. **By hand, with this folder.** Drag `task-assigned.apns` onto the Simulator, or run:

   ```bash
   xcrun simctl push booted com.greguchie.ChoreBoard ios/push-samples/task-assigned.apns
   ```

   To make the tap open a real task, replace the ids with a board and task from
   your local database. With the sample ids it opens a "board not found" screen.

The payload matches `buildPayload` in `src/push/types.ts`: `thread-id` groups a
board's notifications, and the app only follows `choreboard://board/…` links from
a push, never invite links.
