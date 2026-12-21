import { createPublicKey, generateKeyPairSync, verify } from "node:crypto";
import { describe, expect, it, vi } from "vitest";
import { clientSecret, handle } from "@/supabase/functions/revoke-apple/index";

// A throwaway key made for this run, in the same format as Apple's .p8 file.
const pair = generateKeyPairSync("ec", { namedCurve: "P-256" });
const p8 = pair.privateKey.export({ type: "pkcs8", format: "pem" }).toString();
const secrets: Record<string, string> = { APPLE_TEAM_ID: "TEAM123456", APPLE_KEY_ID: "KEY1234567", APPLE_PRIVATE_KEY: p8, SUPABASE_URL: "https://db.test" };
const env = (name: string): string | undefined => secrets[name];

const idToken = (sub: string) => `x.${Buffer.from(JSON.stringify({ sub })).toString("base64url")}.x`;
const reply = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status });

function fakeHttp(options: { sub?: string; user?: Response; token?: Response; revoke?: Response } = {}) {
  return vi.fn(async (url: string | URL | Request) => {
    const path = String(url);
    if (path.endsWith("/auth/v1/user")) return options.user ?? reply({ identities: [{ provider: "apple", identity_data: { sub: "apple-1" } }] });
    if (path.endsWith("/auth/token")) return options.token ?? reply({ id_token: idToken(options.sub ?? "apple-1"), refresh_token: "r1" });
    return options.revoke ?? new Response(null, { status: 200 });
  });
}
const ask = (http: ReturnType<typeof fakeHttp>, headers: Record<string, string> = { authorization: "Bearer jwt", apikey: "pk" }, read = env) =>
  handle(new Request("https://fn.test", { method: "POST", headers, body: JSON.stringify({ code: "c1" }) }), read, http as unknown as typeof fetch);
const called = (http: ReturnType<typeof fakeHttp>, path: string) => http.mock.calls.filter(([url]) => String(url).endsWith(path));

describe("client secret", () => {
  it.each([["as downloaded", p8], ["on one line", p8.replace(/\n/g, " ")], ["with escaped line breaks", p8.replace(/\n/g, "\\n")]])("signs correctly with the key %s", async (_, key) => {
    const token = await clientSecret((name) => (name === "APPLE_PRIVATE_KEY" ? key : secrets[name]), 1_800_000_000_000);
    const [header, payload, signature] = token.split(".");
    const ok = verify("sha256", Buffer.from(`${header}.${payload}`), { key: createPublicKey(pair.privateKey), dsaEncoding: "ieee-p1363" }, Buffer.from(signature, "base64url"));
    expect(ok).toBe(true);
    expect(JSON.parse(Buffer.from(header, "base64url").toString())).toEqual({ alg: "ES256", kid: "KEY1234567" });
    expect(JSON.parse(Buffer.from(payload, "base64url").toString())).toEqual({ iss: "TEAM123456", iat: 1_800_000_000, exp: 1_800_000_300, aud: "https://appleid.apple.com", sub: "dev.dayboard.app" });
  });
});

describe("revoke-apple", () => {
  it("revokes the caller's own Apple access", async () => {
    const http = fakeHttp();
    expect(await (await ask(http)).json()).toEqual({ revoked: true });
    const form = (called(http, "/auth/revoke")[0] as unknown as [string, { body: URLSearchParams }])[1].body;
    expect(form.get("token")).toBe("r1");
    expect(form.get("client_id")).toBe("dev.dayboard.app");
  });
  it("refuses a different Apple account and revokes nothing", async () => {
    const http = fakeHttp({ sub: "apple-2" });
    expect((await ask(http)).status).toBe(403);
    expect(called(http, "/auth/revoke")).toHaveLength(0);
  });
  it("refuses signed-out callers before contacting Apple", async () => {
    expect((await ask(fakeHttp(), {})).status).toBe(401);
    const http = fakeHttp({ user: reply({}, 401) });
    expect((await ask(http)).status).toBe(401);
    expect(called(http, "/auth/token")).toHaveLength(0);
  });
  it("skips people who never used Apple", async () => {
    expect((await ask(fakeHttp({ user: reply({ identities: [{ provider: "google" }] }) }))).status).toBe(409);
  });
  it("reports used codes, Apple failures and missing secrets without leaking anything", async () => {
    const log = vi.spyOn(console, "error").mockImplementation(() => {});
    expect((await ask(fakeHttp({ token: reply({ error: "invalid_grant" }, 400) }))).status).toBe(400);
    expect((await ask(fakeHttp({ token: reply({ error: "invalid_client" }, 400) }))).status).toBe(502);
    expect((await ask(fakeHttp({ revoke: reply({}, 500) }))).status).toBe(502);
    const missing = await ask(fakeHttp(), undefined, (name) => (name === "APPLE_KEY_ID" ? undefined : secrets[name]));
    expect(await missing.json()).toEqual({ error: "not_configured" });
    expect(log.mock.calls.flat().join(" ")).not.toMatch(/jwt|c1|r1|PRIVATE/);
    log.mockRestore();
  });
});
