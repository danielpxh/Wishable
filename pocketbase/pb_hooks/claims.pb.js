/// <reference path="../pb_data/types.d.ts" />
//
// Sets a reservation's hidden `secret` from the X-Claim-Secret header.
//
// `claims.secret` is a hidden field so the API never returns it and other
// visitors can neither read nor filter on it. PocketBase also ignores writes
// to hidden fields from non-superusers, so the secret cannot arrive in the
// request body. This hook copies it from the header on create instead.
//
// The claimer's device generates the secret (32 random bytes, base64url) and
// keeps it locally. The claims deleteRule compares it to the
// X-Claim-Secret header, so only that device can un-reserve.
//
// Verified by scripts/verify-sharing-rules.ps1.

onRecordCreateRequest((e) => {
  // requestInfo() normalizes header names the same way API rules do.
  const secret = String(e.requestInfo().headers["x_claim_secret"] || "");
  if (!/^[A-Za-z0-9_-]{32,64}$/.test(secret)) {
    throw new BadRequestError("A valid X-Claim-Secret header is required.");
  }
  e.record.set("secret", secret);
  e.next();
}, "claims");
