export type DeviceEnvironment = "sandbox" | "production" | "simulator";
export type Device = { token: string; environment: DeviceEnvironment };

/** What we want to tell someone, independent of how it is delivered. */
export type PushMessage = {
  title: string;
  body: string;
  boardId: string;
  taskId: string;
};

/** The JSON Apple (and the Simulator) expect. Custom keys sit beside "aps". */
export type ApsPayload = {
  aps: {
    alert: { title: string; body: string };
    sound: "default";
    "thread-id": string; // groups a board's notifications together
  };
  boardId: string;
  taskId: string;
  /** Where a tap should take you. The app parses it like any other untrusted link. */
  url: string;
};

/** sent: delivered to Apple/the Simulator. invalid-token: the device is gone, forget it.
 * skipped: this sender doesn't handle that kind of device. failed: try again next time. */
export type SendResult = "sent" | "invalid-token" | "skipped" | "failed";

export interface PushSender {
  send(device: Device, payload: ApsPayload): Promise<SendResult>;
}

export function buildPayload(message: PushMessage): ApsPayload {
  return {
    aps: {
      alert: { title: message.title, body: message.body },
      sound: "default",
      "thread-id": message.boardId,
    },
    boardId: message.boardId,
    taskId: message.taskId,
    url: `choreboard://board/${message.boardId}/task/${message.taskId}`,
  };
}
