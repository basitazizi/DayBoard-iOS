// Server only: a small fixed-window rate limiter kept in memory.
//
// Each server instance keeps its own counts, so this is a speed bump against scripts hammering one
// instance, not a global guarantee. Pair it with a Vercel Firewall rate-limit rule for /api/*.

type Window = { start: number; count: number };

const MAX_KEYS = 10_000;

export interface RateLimiter {
  /** Records one request for `key`. Returns 0 when allowed, otherwise the seconds to wait. */
  hit(key: string, now?: number): number;
}

export function createRateLimiter(limit: number, windowMs: number): RateLimiter {
  const windows = new Map<string, Window>();

  function sweep(now: number) {
    for (const [key, window] of windows) if (now - window.start >= windowMs) windows.delete(key);
    // Still too many keys (lots of distinct callers): drop the oldest so memory stays bounded.
    while (windows.size > MAX_KEYS) windows.delete(windows.keys().next().value as string);
  }

  return {
    hit(key, now = Date.now()) {
      if (windows.size > MAX_KEYS) sweep(now);
      const window = windows.get(key);
      if (!window || now - window.start >= windowMs) {
        windows.delete(key);
        windows.set(key, { start: now, count: 1 });
        return 0;
      }
      if (window.count >= limit) return Math.max(1, Math.ceil((window.start + windowMs - now) / 1000));
      window.count += 1;
      return 0;
    }
  };
}

/** The caller's IP address as Vercel reports it. */
export function clientIp(request: Request): string {
  const real = request.headers.get("x-real-ip")?.trim();
  if (real) return real;
  const forwarded = request.headers.get("x-forwarded-for")?.split(",")[0]?.trim();
  return forwarded || "unknown";
}
