-- Up Migration
-- One row per device that can receive push notifications for a user.
-- "simulator" tokens are development-only stand-ins (the iOS Simulator can't
-- get a real APNs token without a paid Apple Developer account).
CREATE TABLE device_tokens (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id       uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  token         text NOT NULL UNIQUE,
  environment   text NOT NULL CHECK (environment IN ('sandbox', 'production', 'simulator')),
  created_at    timestamptz NOT NULL DEFAULT now(),
  last_seen_at  timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX device_tokens_user_id_idx ON device_tokens (user_id);

-- Down Migration
DROP TABLE device_tokens;
