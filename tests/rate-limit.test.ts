import { describe, expect, it } from "vitest";
import { clientIp, createRateLimiter } from "@/lib/rate-limit";

describe("createRateLimiter", () => {
  it("allows up to the limit, then asks the caller to wait", () => {
    const limiter = createRateLimiter(3, 60_000);
    expect([limiter.hit("a", 0), limiter.hit("a", 1), limiter.hit("a", 2)]).toEqual([0, 0, 0]);
    expect(limiter.hit("a", 1_000)).toBe(59);
  });

  it("counts each key separately", () => {
    const limiter = createRateLimiter(1, 60_000);
    expect(limiter.hit("a", 0)).toBe(0);
    expect(limiter.hit("b", 0)).toBe(0);
    expect(limiter.hit("a", 0)).toBeGreaterThan(0);
  });

  it("starts a fresh window once the old one ends", () => {
    const limiter = createRateLimiter(1, 60_000);
    limiter.hit("a", 0);
    expect(limiter.hit("a", 59_999)).toBe(1);
    expect(limiter.hit("a", 60_000)).toBe(0);
  });

  it("keeps memory bounded when many callers show up", () => {
    const limiter = createRateLimiter(1, 60_000);
    for (let i = 0; i < 25_000; i += 1) limiter.hit(`ip-${i}`, 0);
    // The newest callers are still tracked after old ones are dropped.
    expect(limiter.hit("ip-24999", 1)).toBeGreaterThan(0);
  });
});

describe("clientIp", () => {
  it("prefers Vercel's x-real-ip, then the first forwarded address", () => {
    expect(clientIp(new Request("https://x", { headers: { "x-real-ip": "1.2.3.4", "x-forwarded-for": "5.6.7.8" } }))).toBe("1.2.3.4");
    expect(clientIp(new Request("https://x", { headers: { "x-forwarded-for": "5.6.7.8, 10.0.0.1" } }))).toBe("5.6.7.8");
    expect(clientIp(new Request("https://x"))).toBe("unknown");
  });
});
