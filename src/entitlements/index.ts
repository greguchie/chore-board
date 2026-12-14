import type { PoolClient } from "pg";
import { pool } from "../db.js";

// What each plan allows. Premium is what the App Store subscription unlocks.
export const FREE_BOARD_LIMIT = 3;

export type Plan = "free" | "premium";

export type Entitlements = {
  plan: Plan;
  /** Boards you may own; null means no limit. */
  boardLimit: number | null;
  ownedBoards: number;
  canCreateBoard: boolean;
  /** The active subscription, if any. expiresAt includes any billing grace period. */
  productId: string | null;
  expiresAt: string | null;
};

type Queryable = Pick<PoolClient, "query">;

// Active = not refunded/revoked and not yet expired, where a billing grace
// period (Apple retrying a failed renewal) counts as not expired. If several
// overlap (e.g. an upgrade), the one that runs longest wins.
export async function getEntitlements(userId: string, db: Queryable = pool): Promise<Entitlements> {
  const { rows } = await db.query(
    `SELECT
       (SELECT count(*)::int FROM boards WHERE owner_id = $1) AS "ownedBoards",
       s.product_id AS "productId",
       s.ends_at AS "expiresAt"
     FROM (SELECT 1) AS one
     LEFT JOIN LATERAL (
       SELECT product_id, GREATEST(expires_at, grace_period_expires_at) AS ends_at FROM subscriptions
       WHERE user_id = $1 AND revoked_at IS NULL AND GREATEST(expires_at, grace_period_expires_at) > now()
       ORDER BY ends_at DESC LIMIT 1
     ) s ON true`,
    [userId],
  );
  const row = rows[0];
  const premium = row.productId !== null;
  const boardLimit = premium ? null : FREE_BOARD_LIMIT;
  return {
    plan: premium ? "premium" : "free",
    boardLimit,
    ownedBoards: row.ownedBoards,
    canCreateBoard: boardLimit === null || row.ownedBoards < boardLimit,
    productId: row.productId,
    expiresAt: row.expiresAt ? new Date(row.expiresAt).toISOString() : null,
  };
}

export function boardLimitError(limit: number) {
  return {
    error: `The free plan includes ${limit} boards. Upgrade to Premium for more.`,
    code: "board_limit_reached",
    boardLimit: limit,
  };
}

// The App Store products that grant Premium (one subscription group).
export const PREMIUM_PRODUCT_IDS: readonly string[] = [
  "com.greguchie.ChoreBoard.premium.monthly",
  "com.greguchie.ChoreBoard.premium.yearly",
];
