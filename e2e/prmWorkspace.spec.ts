import { expect, test, type Page } from "@playwright/test";
import { createRequire } from "node:module";
import type { AxeResults } from "axe-core";
const require = createRequire(import.meta.url);
const start = "/e2e/prm/index.html";
async function capture(page: Page, name: string) {
  await expect(page.locator(".prm")).toBeVisible();
  expect(
    await page.evaluate(
      () => document.documentElement.scrollWidth <= innerWidth,
    ),
  ).toBe(true);
  expect(await page.content()).not.toContain("PRIVATE_SENTINEL");
  await page.addScriptTag({ path: require.resolve("axe-core/axe.min.js") });
  const result: AxeResults = await page.evaluate(() =>
    (window as any).axe.run(document),
  );
  expect(
    result.violations.filter(
      (v) => v.impact === "serious" || v.impact === "critical",
    ),
  ).toEqual([]);
  await page.screenshot({
    path: `docs/prm-ux-v2/screenshots/${name}.png`,
    fullPage: true,
  });
}
for (const [name, width, height] of [
  ["desktop", 1440, 1000],
  ["mobile", 375, 812],
] as const) {
  test(`${name}: first screen, contact views, Hubs, Personal and Dedupe with axe`, async ({
    page,
  }) => {
    await page.setViewportSize({ width, height });
    await page.goto(start);
    await page
      .getByRole("button", { name: "Claire Sterling General partner" })
      .waitFor();
    await capture(page, `${name}-first`);
    await page
      .getByRole("button", { name: "Claire Sterling General partner" })
      .click();
    await expect(page.getByText("No touch history available.")).toBeVisible();
    await capture(page, `${name}-brief`);
    await page.getByRole("tab", { name: "Brief", exact: true }).focus();
    await page.keyboard.press("ArrowRight");
    await expect(
      page.getByRole("tab", { name: "Intro Paths", exact: true }),
    ).toBeFocused();
    await expect(page.locator(".prm-route")).toHaveCount(1);
    await capture(page, `${name}-paths`);
    await page.getByRole("tab", { name: "Public Intel", exact: true }).click();
    await expect(
      page.getByText(
        "A public partnership announcement is available from the source.",
      ),
    ).toBeVisible();
    await capture(page, `${name}-public-intel`);
    await page.getByRole("button", { name: "Hubs", exact: true }).click();
    await page
      .getByRole("button", { name: "Sam Rivers 1 loaded targets" })
      .click();
    await capture(page, `${name}-hubs`);
    await page
      .getByRole("button", { name: "Claire Sterling", exact: true })
      .click();
    await expect(
      page.getByRole("tab", { name: "Brief", exact: true }),
    ).toHaveAttribute("aria-selected", "true");
    await page.getByRole("button", { name: "Personal", exact: true }).click();
    await page.getByRole("button", { name: "Taylor Hale friend" }).click();
    await expect(page.getByText("Ask about the next trail day.")).toBeVisible();
    await capture(page, `${name}-personal`);
    await page.getByRole("button", { name: "Dedupe", exact: true }).click();
    await expect(
      page.getByRole("button", { name: "Link as same person" }),
    ).toBeVisible();
    await capture(page, `${name}-dedupe`);
    await page.getByRole("button", { name: "Personal", exact: true }).click();
    await expect(
      page.getByRole("button", { name: "Personal", exact: true }),
    ).toHaveAttribute("aria-current", "page");
  });
}
test("dismissal, dedupe and Personal key date survive a browser reload; uncertain retries keep keys", async ({
  page,
}) => {
  await page.goto(start);
  await page
    .getByRole("button", { name: "Claire Sterling General partner" })
    .click();
  await page.getByRole("tab", { name: "Intro Paths" }).click();
  await expect(page.getByRole("combobox", { name: "Route" })).toHaveValue(
    "route-1",
  );
  await page.getByRole("button", { name: "Dismiss path" }).click();
  await expect(page.getByText("Path dismissed.")).toBeVisible();
  await page.reload();
  await page
    .getByRole("button", { name: "Claire Sterling General partner" })
    .click();
  await page.getByRole("tab", { name: "Intro Paths" }).click();
  await expect(page.getByRole("combobox", { name: "Route" })).toHaveValue(
    "route-2",
  );
  await page.getByRole("button", { name: "Dedupe", exact: true }).click();
  await page.evaluate(() => {
    (window as any).prmTest.control.failRpc = true;
  });
  await page.getByRole("button", { name: "Link as same person" }).click();
  await expect(
    page.getByText("Unable to record decision. Try again."),
  ).toBeVisible();
  await page.getByRole("button", { name: "Link as same person" }).click();
  await expect(
    page.getByText("Reversible link recorded. Both contacts remain separate."),
  ).toBeVisible();
  expect(
    await page.evaluate(() => {
      const calls = (window as any).prmTest.rpcCalls.filter(
        (c: any) => c.name === "record_dedupe_decision",
      );
      return JSON.stringify(calls[0]) === JSON.stringify(calls[1]);
    }),
  ).toBe(true);
  await page.goto(`${start}?route=/dedupe-review`);
  await expect(
    page.getByText("No duplicate candidates to review."),
  ).toBeVisible();
  await page.getByRole("button", { name: "Personal", exact: true }).click();
  await page.evaluate(() => {
    (window as any).prmTest.calls.length = 0;
  });
  await page.getByRole("button", { name: "Taylor Hale friend" }).click();
  await page.getByLabel("Date", { exact: true }).fill("2026-12-28");
  await page.getByLabel("Reminder").fill("Birthday reminder");
  await page.getByRole("button", { name: "Save key date" }).click();
  await expect(page.getByText("Key date saved.")).toBeVisible();
  const resources = await page.evaluate(() =>
    (window as any).prmTest.calls.map((c: any) => c.resource),
  );
  expect(
    resources.every((r: string) =>
      ["personal_contacts", "contact_notes", "tasks"].includes(r),
    ),
  ).toBe(true);
  await page.reload();
  await page.getByRole("button", { name: "Personal", exact: true }).click();
  await page.getByRole("button", { name: "Taylor Hale friend" }).click();
  await expect(page.getByText("Birthday reminder")).toBeVisible();
});
test("empty, loading and sanitized errors contain no stale detail", async ({
  page,
}) => {
  await page.goto(start);
  await page
    .getByRole("button", { name: "Claire Sterling General partner" })
    .click();
  await page.evaluate(() => {
    (window as any).prmTest.control.listState = "error";
  });
  await page.getByRole("button", { name: "Personal", exact: true }).click();
  await expect(page.getByRole("alert")).toBeVisible({ timeout: 20000 });
  expect(await page.content()).not.toContain("PRIVATE_SENTINEL");
  await capture(page, "desktop-error");
  await page.evaluate(() => {
    (window as any).prmTest.control.listState = "empty";
  });
  await page.getByRole("button", { name: "Try again" }).click();
  await expect(page.getByText("No personal contacts available.")).toBeVisible();
  await capture(page, "desktop-empty");
  await page.evaluate(() => {
    (window as any).prmTest.control.listState = "loading";
  });
  await page.getByRole("button", { name: "Strategic", exact: true }).click();
  await expect(
    page.getByRole("status").filter({ hasText: "Loading…" }),
  ).toBeVisible();
  await capture(page, "desktop-loading");
  await expect(page.locator('[aria-label="Selected contact"]')).toHaveCount(0);
});
