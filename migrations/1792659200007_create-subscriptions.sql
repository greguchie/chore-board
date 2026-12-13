-- Up Migration
-- One row per App Store subscription (StoreKit 2 "original transaction"), kept
-- up to date as it renews, expires or is refunded. The server decides what a
-- user may do from this table, never from what the app says it bought.
CREATE TABLE subscriptions (
  id                       uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id                  uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  product_id               text NOT NULL,
  -- Stays the same across renewals, so it identifies the subscription.
  original_transaction_id  text NOT NULL UNIQUE,
  latest_transaction_id    text NOT NULL,
  environment              text NOT NULL CHECK (environment IN ('Production', 'Sandbox', 'Xcode')),
  expires_at               timestamptz NOT NULL,
  -- Set when Apple refunds or revokes it; access ends immediately.
  revoked_at               timestamptz,
  created_at               timestamptz NOT NULL DEFAULT now(),
  updated_at               timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX subscriptions_user_id_idx ON subscriptions (user_id);

-- Down Migration
DROP TABLE subscriptions;
