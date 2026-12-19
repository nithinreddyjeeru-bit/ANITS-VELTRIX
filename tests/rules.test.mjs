import { test } from "node:test";
import assert from "node:assert/strict";
import { levelFromXp } from "../src/lib/xp.ts";
import { dashboardPathForRole } from "../src/lib/auth-redirect.ts";

for (const [xp, level] of [[-1, 1], [0, 1], [999, 1], [1000, 2], [1999, 2], [2000, 3]]) {
  test(`${xp} XP gives level ${level}`, () => {
    assert.equal(levelFromXp(xp), level);
  });
}

for (const [role, dashboard] of [
  ["admin", "admin"], ["club_admin", "club"], ["student", "student"],
  ["unknown", "student"], [null, "student"], [undefined, "student"],
]) {
  test(`dashboard for ${role} is ${dashboard}`, () => {
    assert.equal(dashboardPathForRole(role), "/dashboard/" + dashboard);
  });
}
