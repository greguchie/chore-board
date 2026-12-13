-- Up Migration
-- Xcode's StoreKit testing numbers transactions from "0" again whenever test
-- transactions are cleared, so original_transaction_id alone isn't unique
-- across test users. Ownership is already guaranteed by the signed
-- appAccountToken (a transaction is only ever accepted for the account in it),
-- so key the row by environment, original transaction and user.
ALTER TABLE subscriptions DROP CONSTRAINT subscriptions_original_transaction_id_key;
ALTER TABLE subscriptions
  ADD CONSTRAINT subscriptions_environment_original_user_key
  UNIQUE (environment, original_transaction_id, user_id);

-- Down Migration
ALTER TABLE subscriptions DROP CONSTRAINT subscriptions_environment_original_user_key;
ALTER TABLE subscriptions ADD CONSTRAINT subscriptions_original_transaction_id_key UNIQUE (original_transaction_id);
