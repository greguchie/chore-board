-- Up Migration
-- App Store Server Notifications v2: Apple tells the server about renewals,
-- refunds, expiry and billing problems, so a subscription stays correct even
-- when the app is never opened again.

-- signedDate of the last App Store notification applied to the row. Apple may
-- deliver notifications late or out of order; an older one never overwrites
-- a newer one. NULL until the first notification (rows created by the app).
ALTER TABLE subscriptions ADD COLUMN notification_signed_at timestamptz;
-- Apple keeps Premium working while it retries a failed renewal payment
-- (billing grace period). Access lasts until the later of this and expires_at.
ALTER TABLE subscriptions ADD COLUMN grace_period_expires_at timestamptz;

-- Every notification Apple sent, by its unique id. Apple retries until it gets
-- a 200, so the same notification can arrive more than once: the second copy
-- finds its row here and changes nothing.
CREATE TABLE appstore_notifications (
  notification_uuid        uuid PRIMARY KEY,
  notification_type        text NOT NULL,
  subtype                  text,
  environment              text NOT NULL,
  original_transaction_id  text,
  -- applied: changed a subscription. ignored: nothing to change (a TEST
  -- notification, another app's product, an account that no longer exists).
  outcome                  text NOT NULL CHECK (outcome IN ('applied', 'ignored')),
  signed_at                timestamptz NOT NULL,
  received_at              timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX appstore_notifications_original_transaction_id_idx
  ON appstore_notifications (original_transaction_id);

-- Down Migration
DROP TABLE appstore_notifications;
ALTER TABLE subscriptions DROP COLUMN grace_period_expires_at;
ALTER TABLE subscriptions DROP COLUMN notification_signed_at;
