import { describe, expect, it } from "vitest";
import { normalizePrefs } from "@/lib/personalize";

// The native iPhone app keeps its own look and Today layout under `prefs.ios`.
// The web (and the Android app, which runs the web) must keep that object when it
// reads and saves settings, and must never use it for its own look.

const iPhoneLook = {
  accent: "teal",
  font: "friendly",
  backdrop: "aurora",
  widgets: [
    { id: "upNext", visible: true, column: "main" },
    { id: "habits", visible: true, column: "main" }
  ]
};

describe("iPhone settings in user_settings.prefs", () => {
  it("survive the web reading settings", () => {
    const prefs = normalizePrefs({ version: 2, accent: "rose", ios: iPhoneLook }) as unknown as Record<string, unknown>;
    expect(prefs.ios).toEqual(iPhoneLook);
  });

  it("survive the web saving a change", () => {
    // Same as setPrefs in lib/theme.tsx: normalize the current prefs merged with the change, then save them whole.
    const loaded = normalizePrefs({ version: 2, accent: "rose", ios: iPhoneLook });
    const saved = normalizePrefs({ ...loaded, accent: "blue", clock24: true }) as unknown as Record<string, unknown>;
    expect(saved.ios).toEqual(iPhoneLook);
    expect(saved.accent).toBe("blue");
    expect(saved.clock24).toBe(true);
  });

  it("never change the web's own look or layout", () => {
    const web = normalizePrefs({ version: 2, accent: "rose", font: "classic", backdrop: "dots" });
    const withIPhone = normalizePrefs({ version: 2, accent: "rose", font: "classic", backdrop: "dots", ios: iPhoneLook });
    expect(withIPhone.accent).toBe("rose");
    expect(withIPhone.font).toBe("classic");
    expect(withIPhone.backdrop).toBe("dots");
    expect(withIPhone.widgets).toEqual(web.widgets);
  });

  it("leave shared settings shared", () => {
    // Written by the iPhone: shared keys at the top level, its own look under `ios`.
    const fromIPhone = normalizePrefs({ version: 2, clock24: true, weekStart: 1, focusGoalMinutes: 90, ios: iPhoneLook });
    expect(fromIPhone.clock24).toBe(true);
    expect(fromIPhone.weekStart).toBe(1);
    expect(fromIPhone.focusGoalMinutes).toBe(90);
    expect(fromIPhone.accent).toBe("mono");
  });
});
