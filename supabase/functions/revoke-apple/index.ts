// Supabase Edge Function: ends DayBoard's Sign in with Apple access for the person deleting their account.
//
// The iPhone app asks for Face ID again right before deletion and sends the fresh, single-use
// authorization code here. This function checks who is calling, trades the code with Apple, makes sure
// the Apple account is the one linked to that person, and revokes it. The app then calls
// delete_my_account(). Nothing is stored, and codes, tokens and keys are never logged.
//
// Secrets (Supabase → Edge Functions → Secrets):
//   APPLE_TEAM_ID      10-character Team ID
//   APPLE_KEY_ID       10-character Key ID of the Sign in with Apple key
//   APPLE_PRIVATE_KEY  the whole .p8 file, including the BEGIN and END lines

declare const Deno: { env: { get(name: string): string | undefined }; serve(handler: (request: Request) => Promise<Response>): void };

const CLIENT_ID = "dev.dayboard.app"; // the iPhone app's bundle ID; public, so not a secret
const APPLE = "https://appleid.apple.com";
const TIMEOUT_MS = 10_000;

type Env = (name: string) => string | undefined;

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json", "Cache-Control": "no-store" } });
}

function base64url(data: Uint8Array | string) {
  const bytes = typeof data === "string" ? new TextEncoder().encode(data) : data;
  return btoa(String.fromCharCode(...bytes)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

/** Reads a .p8 key, whether its line breaks survived pasting or not. */
export function keyBytes(p8: string) {
  const body = p8.replace(/-----(BEGIN|END) PRIVATE KEY-----/g, "").replace(/\\n/g, "").replace(/[\s"']/g, "");
  return Uint8Array.from(atob(body), (char) => char.charCodeAt(0));
}

/** The short-lived signed token Apple accepts as this app's client secret. */
export async function clientSecret(env: Env, now = Date.now()) {
  const team = env("APPLE_TEAM_ID")?.trim();
  const kid = env("APPLE_KEY_ID")?.trim();
  const p8 = env("APPLE_PRIVATE_KEY");
  if (!team || !kid || !p8) throw new Error("missing_secrets");
  const iat = Math.floor(now / 1000);
  const unsigned = `${base64url(JSON.stringify({ alg: "ES256", kid }))}.${base64url(JSON.stringify({ iss: team, iat, exp: iat + 300, aud: APPLE, sub: CLIENT_ID }))}`;
  const key = await crypto.subtle.importKey("pkcs8", keyBytes(p8), { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  const signature = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, new TextEncoder().encode(unsigned));
  return `${unsigned}.${base64url(new Uint8Array(signature))}`;
}

function subjectOf(idToken: unknown): string | null {
  if (typeof idToken !== "string") return null;
  try {
    return JSON.parse(atob(idToken.split(".")[1].replace(/-/g, "+").replace(/_/g, "/"))).sub ?? null;
  } catch {
    return null;
  }
}

export async function handle(request: Request, env: Env, http: typeof fetch = fetch): Promise<Response> {
  if (request.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  const authorization = request.headers.get("authorization");
  const apikey = request.headers.get("apikey");
  if (!authorization?.startsWith("Bearer ") || !apikey) return json({ error: "signed_out" }, 401);

  const post = (path: string, form: Record<string, string>) =>
    http(`${APPLE}${path}`, { method: "POST", body: new URLSearchParams(form), signal: AbortSignal.timeout(TIMEOUT_MS) });

  try {
    // Supabase itself says who this is; the app can't claim to be someone else.
    const who = await http(`${env("SUPABASE_URL")}/auth/v1/user`, { headers: { authorization, apikey }, signal: AbortSignal.timeout(TIMEOUT_MS) });
    if (!who.ok) return json({ error: "signed_out" }, 401);
    const user = (await who.json()) as { identities?: { provider: string; identity_data?: { sub?: string } }[] };
    const linked = (user.identities ?? []).filter((identity) => identity.provider === "apple").map((identity) => identity.identity_data?.sub);
    if (linked.length === 0) return json({ error: "no_apple_identity" }, 409);

    const body = (await request.json().catch(() => null)) as { code?: unknown } | null;
    const code = body?.code;
    if (typeof code !== "string" || !code || code.length > 2000) return json({ error: "bad_request" }, 400);

    const secret = await clientSecret(env);
    const exchange = await post("/auth/token", { client_id: CLIENT_ID, client_secret: secret, code, grant_type: "authorization_code" });
    const tokens = (await exchange.json().catch(() => ({}))) as Record<string, unknown>;
    if (!exchange.ok) {
      // Apple's short error name only: invalid_client = wrong secrets, invalid_grant = used or expired code.
      const reason = tokens.error === "invalid_client" ? "invalid_client" : tokens.error === "invalid_grant" ? "invalid_grant" : "other";
      console.error(`apple exchange failed: ${reason}`);
      return json({ error: reason === "invalid_grant" ? "code_rejected" : "apple_unavailable" }, reason === "invalid_grant" ? 400 : 502);
    }

    const subject = subjectOf(tokens.id_token);
    if (!subject || !linked.includes(subject)) return json({ error: "different_apple_account" }, 403);

    const token = tokens.refresh_token ?? tokens.access_token;
    if (typeof token !== "string") return json({ error: "apple_unavailable" }, 502);
    const revoked = await post("/auth/revoke", {
      client_id: CLIENT_ID,
      client_secret: secret,
      token,
      token_type_hint: tokens.refresh_token ? "refresh_token" : "access_token"
    });
    if (!revoked.ok) {
      console.error(`apple revoke failed: ${revoked.status}`);
      return json({ error: "apple_unavailable" }, 502);
    }
    return json({ revoked: true });
  } catch (error) {
    const missing = error instanceof Error && error.message === "missing_secrets";
    // The error's details could include request data, so only its kind is logged.
    console.error(missing ? "apple secrets are missing" : `revoke-apple failed: ${error instanceof Error ? error.name : "unknown"}`);
    return json({ error: missing ? "not_configured" : "apple_unavailable" }, 502);
  }
}

if (typeof Deno !== "undefined") Deno.serve((request) => handle(request, (name) => Deno.env.get(name)));
