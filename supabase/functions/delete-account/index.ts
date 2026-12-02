import { createRemoteJWKSet, customFetch, importPKCS8, jwtVerify, SignJWT } from "npm:jose@6.2.19";

const appleOrigin = "https://appleid.apple.com";

type ReadEnv = (name: string) => string | undefined;
type Identity = { provider?: string; identity_data?: { sub?: string } };
type AuthUser = { id?: string; role?: string; is_anonymous?: boolean; identities?: Identity[] };
type DeletionRequest = { appleAuthorizationCode?: string; confirmAppleRevocationUnavailable?: boolean };
type AppleRevocation = "revoked" | "manual_required" | "not_applicable";

class RequestError extends Error {
  constructor(readonly status: number, readonly code: string, message: string) {
    super(message);
  }
}

function json(body: Record<string, string | boolean>, status = 200): Response {
  return Response.json(body, { status, headers: { "Cache-Control": "no-store" } });
}

function appleUnavailable(): RequestError {
  return new RequestError(503, "apple_revocation_failed", "Apple sign-in access could not be revoked. Try again.");
}

function projectKey(readEnv: ReadEnv, name: string, legacyName: string): string {
  const configured = readEnv(name);
  if (configured) {
    const keys = JSON.parse(configured);
    if (typeof keys?.default === "string" && keys.default) return keys.default;
  }
  const legacy = readEnv(legacyName);
  if (!legacy) throw new Error("Supabase API key is missing");
  return legacy;
}

async function readRequest(request: Request): Promise<DeletionRequest> {
  try {
    const raw = await request.text();
    if (raw.length > 4096) throw new Error("Deletion request is too large");
    const body = JSON.parse(raw);
    if (!body || typeof body !== "object" || Array.isArray(body)) throw new Error("Invalid request body");
    if (Object.keys(body).some((key) => key !== "appleAuthorizationCode" && key !== "confirmAppleRevocationUnavailable")) {
      throw new Error("Unexpected request field");
    }
    if ("appleAuthorizationCode" in body && (
      typeof body.appleAuthorizationCode !== "string" || !body.appleAuthorizationCode.trim()
    )) throw new Error("Invalid Apple authorization code");
    if ("confirmAppleRevocationUnavailable" in body && typeof body.confirmAppleRevocationUnavailable !== "boolean") {
      throw new Error("Invalid Apple revocation confirmation");
    }
    if (body.appleAuthorizationCode && body.confirmAppleRevocationUnavailable) {
      throw new Error("Conflicting Apple revocation options");
    }
    return body;
  } catch {
    throw new RequestError(400, "invalid_request", "The account deletion request is invalid.");
  }
}

async function currentUser(fetcher: typeof fetch, projectURL: string, key: string, authorization: string) {
  const response = await fetcher(`${projectURL}/auth/v1/user`, {
    headers: { apikey: key, Authorization: authorization },
    redirect: "error",
    signal: AbortSignal.timeout(10000),
  });
  if (response.status === 401 || response.status === 403) {
    throw new RequestError(401, "unauthorized", "Sign in again to delete this account.");
  }
  if (!response.ok) throw new Error("Supabase Auth lookup failed");

  const user: AuthUser = await response.json();
  if (!user.id || user.role !== "authenticated" || user.is_anonymous) {
    throw new RequestError(401, "unauthorized", "Sign in again to delete this account.");
  }
  if (!Array.isArray(user.identities)) throw new Error("Supabase Auth identities were missing");
  return { id: user.id, identities: user.identities };
}

async function revokeAppleAccess(
  fetcher: typeof fetch,
  readEnv: ReadEnv,
  signingKeys: ReturnType<typeof createRemoteJWKSet>,
  authorizationCode: string,
  expectedSubject: string,
) {
  try {
    const teamID = readEnv("APPLE_TEAM_ID");
    const clientID = readEnv("APPLE_CLIENT_ID");
    const keyID = readEnv("APPLE_KEY_ID");
    const privateKeyPEM = readEnv("APPLE_PRIVATE_KEY");
    if (!teamID || !clientID || !keyID || !privateKeyPEM) throw appleUnavailable();

    const privateKey = await importPKCS8(privateKeyPEM.replaceAll("\\n", "\n"), "ES256");
    const clientSecret = await new SignJWT({})
      .setProtectedHeader({ alg: "ES256", kid: keyID })
      .setIssuer(teamID)
      .setSubject(clientID)
      .setAudience(appleOrigin)
      .setIssuedAt()
      .setExpirationTime("5m")
      .sign(privateKey);
    const client = { client_id: clientID, client_secret: clientSecret };

    const exchange = await fetcher(`${appleOrigin}/auth/token`, {
      method: "POST",
      body: new URLSearchParams({ ...client, grant_type: "authorization_code", code: authorizationCode }),
      redirect: "error",
      signal: AbortSignal.timeout(10000),
    });
    const tokens = await exchange.json();
    if (!exchange.ok) {
      if (exchange.status === 400 && tokens?.error === "invalid_grant") {
        throw new RequestError(400, "apple_authorization_invalid", "Authorize with Apple again to get a fresh code.");
      }
      throw appleUnavailable();
    }
    if (typeof tokens?.id_token !== "string") throw appleUnavailable();

    const { payload } = await jwtVerify(tokens.id_token, signingKeys, {
      issuer: appleOrigin,
      audience: clientID,
      algorithms: ["RS256"],
      requiredClaims: ["exp", "sub"],
    });
    if (payload.sub !== expectedSubject) {
      throw new RequestError(403, "apple_identity_mismatch", "Use the Apple Account linked to this PourSTL account.");
    }

    const usesRefreshToken = typeof tokens.refresh_token === "string" && tokens.refresh_token.length > 0;
    const token = usesRefreshToken ? tokens.refresh_token : tokens.access_token;
    if (typeof token !== "string" || !token) throw appleUnavailable();
    const revocation = await fetcher(`${appleOrigin}/auth/revoke`, {
      method: "POST",
      body: new URLSearchParams({
        ...client,
        token,
        token_type_hint: usesRefreshToken ? "refresh_token" : "access_token",
      }),
      redirect: "error",
      signal: AbortSignal.timeout(10000),
    });
    if (!revocation.ok) throw appleUnavailable();
  } catch (error) {
    if (error instanceof RequestError) throw error;
    throw appleUnavailable();
  }
}

export function createDeleteAccountHandler(readEnv: ReadEnv, fetcher: typeof fetch = fetch) {
  const signingKeys = createRemoteJWKSet(new URL(`${appleOrigin}/auth/keys`), { [customFetch]: fetcher });

  return async (request: Request): Promise<Response> => {
    if (request.method !== "POST") {
      return json({ code: "method_not_allowed", message: "Use POST to delete an account." }, 405);
    }

    try {
      const authorization = request.headers.get("Authorization");
      if (!authorization || !/^Bearer \S+$/i.test(authorization)) {
        throw new RequestError(401, "unauthorized", "Sign in again to delete this account.");
      }
      const projectURL = readEnv("SUPABASE_URL")?.replace(/\/+$/, "");
      if (!projectURL) throw new Error("Supabase URL is missing");

      const publicKey = projectKey(readEnv, "SUPABASE_PUBLISHABLE_KEYS", "SUPABASE_ANON_KEY");
      const serviceKey = projectKey(readEnv, "SUPABASE_SECRET_KEYS", "SUPABASE_SERVICE_ROLE_KEY");
      const user = await currentUser(fetcher, projectURL, publicKey, authorization);
      const body = await readRequest(request);
      const appleIdentities = user.identities.filter((identity) => identity.provider === "apple");
      let appleRevocation: AppleRevocation = "not_applicable";

      if (appleIdentities.length) {
        if (body.confirmAppleRevocationUnavailable) {
          appleRevocation = "manual_required";
        } else if (!body.appleAuthorizationCode) {
          throw new RequestError(400, "apple_code_required", "Authorize with Apple to delete this account.");
        } else {
          const subject = appleIdentities[0]?.identity_data?.sub;
          if (appleIdentities.length !== 1 || typeof subject !== "string" || !subject) throw appleUnavailable();
          await revokeAppleAccess(fetcher, readEnv, signingKeys, body.appleAuthorizationCode, subject);
          appleRevocation = "revoked";
        }
      } else if (body.appleAuthorizationCode || body.confirmAppleRevocationUnavailable) {
        throw new RequestError(400, "invalid_request", "This PourSTL account does not use Sign in with Apple.");
      }

      const headers = new Headers({ apikey: serviceKey, "Content-Type": "application/json" });
      // Legacy service keys are JWTs. Current secret keys use the apikey header.
      if (!serviceKey.startsWith("sb_secret_")) headers.set("Authorization", `Bearer ${serviceKey}`);
      const deletion = await fetcher(`${projectURL}/auth/v1/admin/users/${encodeURIComponent(user.id)}`, {
        method: "DELETE",
        headers,
        body: JSON.stringify({ should_soft_delete: false }),
        redirect: "error",
        signal: AbortSignal.timeout(10000),
      });
      // A concurrent deletion can remove the same authenticated user first.
      if (!deletion.ok && (deletion.status !== 404 || (await deletion.json())?.error_code !== "user_not_found")) {
        throw new Error("Supabase account deletion failed");
      }

      return json({ deleted: true, appleRevocation });
    } catch (error) {
      if (error instanceof RequestError) return json({ code: error.code, message: error.message }, error.status);
      return json({ code: "deletion_unavailable", message: "Account deletion is temporarily unavailable. Try again." }, 503);
    }
  };
}

if (import.meta.main) Deno.serve(createDeleteAccountHandler((name) => Deno.env.get(name)));
