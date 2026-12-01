/// <reference path="../pb_data/types.d.ts" />
//
// Shared lists + gift reservations ("claims") for Wishable.
//
// Three collections, created in dependency order:
//
//   shares       one row per published list. `token` is a server-generated,
//                24-char random capability (~143 bits). Anyone holding the
//                token can read the list; only the owner can change it.
//   share_items  the published copy of each Wish on a list. Visitors read
//                this, never the private `wishes` collection, so they only
//                ever see the fields the owner chose to publish.
//   claims       "I'll get this" reservations. A unique index on `item`
//                allows at most one claim per item, so two visitors racing
//                to reserve the same gift cannot both win.
//
// Capability tokens travel in request headers (X-Share-Token,
// X-Claim-Secret), not in the URL, so they stay out of access logs.
// PocketBase exposes them to rules as @request.headers.x_share_token etc.
//
// claims.secret is hidden, and PocketBase ignores hidden-field writes from
// non-superusers, so pb_hooks/claims.pb.js fills it from the X-Claim-Secret
// header on create. Without that hook, every reservation is rejected.
//
// The surprise rule: claims are never listed to, and cannot be created by,
// the authenticated list owner. This is a courtesy boundary for the owner's
// own app, not secrecy against someone who opens their own link signed out.
//
// Rules are verified end to end by scripts/verify-sharing-rules.ps1.

const OWNER_ONLY = '@request.auth.id != "" && owner = @request.auth.id';
const HAS_TOKEN = '@request.headers.x_share_token != ""';

migrate((app) => {
  const users = app.findCollectionByNameOrId("users");

  // --- shares --------------------------------------------------------------
  const shares = new Collection({
    type: "base",
    name: "shares",
    listRule: `(${OWNER_ONLY}) || (${HAS_TOKEN} && token = @request.headers.x_share_token)`,
    viewRule: `(${OWNER_ONLY}) || (${HAS_TOKEN} && token = @request.headers.x_share_token)`,
    // The token is always server-generated: clients may not choose it.
    createRule: '@request.auth.id != "" && @request.body.owner = @request.auth.id && @request.body.token:isset = false',
    // Owner and token are immutable. To rotate a link, delete and re-share.
    updateRule: `${OWNER_ONLY} && @request.body.owner:isset = false && @request.body.token:isset = false`,
    deleteRule: OWNER_ONLY,
    fields: [
      {
        name: "id", type: "text", system: true, primaryKey: true, required: true,
        min: 15, max: 15, pattern: "^[a-z0-9]+$", autogeneratePattern: "[a-z0-9]{15}",
      },
      {
        name: "owner", type: "relation", required: true,
        collectionId: users.id, maxSelect: 1, cascadeDelete: true,
      },
      {
        name: "token", type: "text", required: true,
        min: 24, max: 24, pattern: "^[A-Za-z0-9]+$", autogeneratePattern: "[A-Za-z0-9]{24}",
      },
      { name: "title", type: "text", required: true, min: 1, max: 80 },
      // Empty = the share publishes every Wish; otherwise one category.
      { name: "categoryName", type: "text", max: 80 },
      { name: "created", type: "autodate", onCreate: true, onUpdate: false },
      { name: "updated", type: "autodate", onCreate: true, onUpdate: true },
    ],
    indexes: [
      "CREATE UNIQUE INDEX idx_shares_token ON shares (token)",
      "CREATE INDEX idx_shares_owner ON shares (owner)",
    ],
  });
  app.save(shares);

  // --- share_items ---------------------------------------------------------
  const ITEM_OWNER = '@request.auth.id != "" && share.owner = @request.auth.id';
  const ITEM_READ = `(${ITEM_OWNER}) || (${HAS_TOKEN} && share.token = @request.headers.x_share_token)`;
  const items = new Collection({
    type: "base",
    name: "share_items",
    listRule: ITEM_READ,
    viewRule: ITEM_READ,
    createRule: ITEM_OWNER,
    // An item may not be moved onto another list.
    updateRule: `${ITEM_OWNER} && @request.body.share:isset = false`,
    deleteRule: ITEM_OWNER,
    fields: [
      {
        name: "id", type: "text", system: true, primaryKey: true, required: true,
        min: 15, max: 15, pattern: "^[a-z0-9]+$", autogeneratePattern: "[a-z0-9]{15}",
      },
      {
        name: "share", type: "relation", required: true,
        collectionId: shares.id, maxSelect: 1, cascadeDelete: true,
      },
      // The local Wish UUID this item was published from.
      { name: "wishId", type: "text", required: true, min: 1, max: 64 },
      { name: "title", type: "text", required: true, min: 1, max: 200 },
      { name: "description", type: "text", max: 2000 },
      {
        name: "priority", type: "select", maxSelect: 1,
        values: ["low", "medium", "high"],
      },
      {
        name: "status", type: "select", maxSelect: 1,
        values: ["active", "in progress", "completed"],
      },
      { name: "position", type: "number", onlyInt: true },
      { name: "created", type: "autodate", onCreate: true, onUpdate: false },
      { name: "updated", type: "autodate", onCreate: true, onUpdate: true },
    ],
    indexes: [
      "CREATE UNIQUE INDEX idx_share_items_wish ON share_items (share, wishId)",
    ],
  });
  app.save(items);

  // --- claims --------------------------------------------------------------
  // Visitor = holds the list token and is not the signed-in owner.
  const VISITOR =
    `${HAS_TOKEN} && item.share.token = @request.headers.x_share_token && ` +
    '(@request.auth.id = "" || item.share.owner != @request.auth.id)';
  const claims = new Collection({
    type: "base",
    name: "claims",
    listRule: VISITOR,
    viewRule: VISITOR,
    // Fulfilled items cannot be reserved.
    createRule: `${VISITOR} && item.status != "completed"`,
    // Claims are immutable; un-reserve by deleting.
    updateRule: null,
    // Only the device holding the claim's secret can remove it.
    deleteRule:
      `${HAS_TOKEN} && item.share.token = @request.headers.x_share_token && ` +
      '@request.headers.x_claim_secret != "" && secret = @request.headers.x_claim_secret',
    fields: [
      {
        name: "id", type: "text", system: true, primaryKey: true, required: true,
        min: 15, max: 15, pattern: "^[a-z0-9]+$", autogeneratePattern: "[a-z0-9]{15}",
      },
      {
        name: "item", type: "relation", required: true,
        collectionId: items.id, maxSelect: 1, cascadeDelete: true,
      },
      { name: "claimerName", type: "text", required: true, min: 1, max: 40 },
      // Hidden: never returned by the API, so other visitors cannot read it
      // and un-reserve someone else's claim. Set by pb_hooks/claims.pb.js.
      {
        name: "secret", type: "text", required: true, hidden: true,
        min: 32, max: 64, pattern: "^[A-Za-z0-9_-]+$",
      },
      { name: "created", type: "autodate", onCreate: true, onUpdate: false },
    ],
    indexes: [
      // One claim per item: the database, not the client, settles races.
      "CREATE UNIQUE INDEX idx_claims_item ON claims (item)",
    ],
  });
  app.save(claims);
}, (app) => {
  for (const name of ["claims", "share_items", "shares"]) {
    const collection = app.findCollectionByNameOrId(name);
    app.delete(collection);
  }
});
