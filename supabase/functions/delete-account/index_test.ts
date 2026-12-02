import assert from "node:assert/strict";
import { exportJWK, exportPKCS8, generateKeyPair, jwtVerify, SignJWT } from "npm:jose@6.2.19";
import { createDeleteAccountHandler } from "./index.ts";

const origin = "https://pourstl-test.invalid";
const appleOrigin = "https://appleid.apple.com";
const authUserID = "23b0240c-046c-4f94-8755-6024f713e41d";
const appleSubject = "linked-apple-account";
const clientID = "bar.pourstl.app";

function request(body: Record<string, unknown>, authorization = "Bearer test-user-token") {
  return new Request(`${origin}/functions/v1/delete-account`, {
    method: "POST",
    headers: { Authorization: authorization, "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
}

function environment(applePrivateKey?: string) {
  const config: Record<string, string> = {
    SUPABASE_URL: origin,
    SUPABASE_PUBLISHABLE_KEYS: JSON.stringify({ default: "sb_publishable_mock" }),
    SUPABASE_SECRET_KEYS: JSON.stringify({ default: "sb_secret_mock" }),
    APPLE_CLIENT_ID: clientID,
    APPLE_TEAM_ID: "TESTTEAMID",
    APPLE_KEY_ID: "TESTKEYID",
    APPLE_PRIVATE_KEY: applePrivateKey ?? "",
  };
  return (key: string) => config[key];
}

function verifiedUser(usesApple: boolean) {
  const identity = usesApple ? { provider: "apple", identity_data: { sub: appleSubject } } : { provider: "email" };
  return Response.json({ id: authUserID, role: "authenticated", identities: [identity] });
}

Deno.test("rejects a missing Bearer token before calling Supabase", async () => {
  const handle = createDeleteAccountHandler(environment(), () => {
    throw new Error("unauthorized request made an upstream call");
  });
  const response = await handle(request({}, ""));
  assert.equal(response.status, 401);
});

Deno.test("email deletion targets only the user verified by Supabase Auth", async () => {
  let deleteCount = 0;
  const handle = createDeleteAccountHandler(environment(), async (input, init) => {
    if (String(input) === `${origin}/auth/v1/user`) return verifiedUser(false);
    assert.equal(String(input), `${origin}/auth/v1/admin/users/${authUserID}`);
    assert.equal(init?.method, "DELETE");
    assert.deepEqual(JSON.parse(String(init?.body)), { should_soft_delete: false });
    const headers = new Headers(init?.headers);
    assert.equal(headers.get("apikey"), "sb_secret_mock");
    assert.equal(headers.get("authorization"), null);
    deleteCount++;
    return new Response(null, { status: 204 });
  });

  const spoofed = await handle(request({ userID: "someone-else" }));
  assert.equal(spoofed.status, 400);
  assert.equal(deleteCount, 0);
  const response = await handle(request({}));
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { deleted: true, appleRevocation: "not_applicable" });
  assert.equal(deleteCount, 1);
});

Deno.test("Apple deletion requires reauthorization or a confirmed manual revocation", async () => {
  let deleteCount = 0;
  const handle = createDeleteAccountHandler(environment(), async (input) => {
    if (String(input) === `${origin}/auth/v1/user`) return verifiedUser(true);
    assert.equal(String(input), `${origin}/auth/v1/admin/users/${authUserID}`);
    deleteCount++;
    return new Response(null, { status: 204 });
  });
  const missing = await handle(request({}));
  assert.equal(missing.status, 400);
  assert.equal((await missing.json()).code, "apple_code_required");
  assert.equal(deleteCount, 0);
  const response = await handle(request({ confirmAppleRevocationUnavailable: true }));
  assert.deepEqual(await response.json(), { deleted: true, appleRevocation: "manual_required" });
  assert.equal(deleteCount, 1);
});

Deno.test("revokes the linked Apple account and rejects a different signed Apple identity", async () => {
  const developerKey = await generateKeyPair("ES256", { extractable: true });
  const appleKey = await generateKeyPair("RS256", { extractable: true });
  const jwk = { ...await exportJWK(appleKey.publicKey), alg: "RS256", kid: "apple-test" };
  const sideEffects: string[] = [];
  const handle = createDeleteAccountHandler(environment(await exportPKCS8(developerKey.privateKey)), async (input, init) => {
    switch (String(input)) {
      case `${origin}/auth/v1/user`:
        return verifiedUser(true);
      case `${appleOrigin}/auth/token`: {
        const form = new URLSearchParams(String(init?.body));
        assert.equal(form.get("client_id"), clientID);
        await jwtVerify(form.get("client_secret") ?? "", developerKey.publicKey, {
          algorithms: ["ES256"], issuer: "TESTTEAMID", audience: appleOrigin, subject: clientID,
        });
        const subject = form.get("code") === "matching-code" ? appleSubject : "other-apple-account";
        const idToken = await new SignJWT({})
          .setProtectedHeader({ alg: "RS256", kid: jwk.kid })
          .setSubject(subject)
          .setIssuer(appleOrigin)
          .setAudience(clientID)
          .setExpirationTime("5m")
          .sign(appleKey.privateKey);
        return Response.json({ id_token: idToken, refresh_token: "apple-test-refresh-token" });
      }
      case `${appleOrigin}/auth/keys`:
        return Response.json({ keys: [jwk] });
      case `${appleOrigin}/auth/revoke`: {
        const form = new URLSearchParams(String(init?.body));
        assert.equal(form.get("token"), "apple-test-refresh-token");
        assert.equal(form.get("token_type_hint"), "refresh_token");
        sideEffects.push("revoke");
        return new Response(null, { status: 200 });
      }
      case `${origin}/auth/v1/admin/users/${authUserID}`:
        sideEffects.push("delete");
        return new Response(null, { status: 204 });
      default:
        throw new Error(`Unexpected request: ${String(input)}`);
    }
  });
  const mismatch = await handle(request({ appleAuthorizationCode: "other-code" }));
  assert.equal(mismatch.status, 403);
  assert.equal((await mismatch.json()).code, "apple_identity_mismatch");
  assert.deepEqual(sideEffects, []);

  const response = await handle(request({ appleAuthorizationCode: "matching-code" }));
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { deleted: true, appleRevocation: "revoked" });
  assert.deepEqual(sideEffects, ["revoke", "delete"]);
});
