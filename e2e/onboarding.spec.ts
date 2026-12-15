import { test, expect } from "./fixtures";

test("provisioned Pat completes the PRM contact walkthrough", async ({
  page,
  createSales,
  menu,
  isMobile,
  dismissToast,
}, testInfo) => {
  await createSales({
    email: "john@doe.com",
    password: "password",
    first_name: "John",
    last_name: "Doe",
  });
  let restRequests = 0;
  await page.route("**/rest/v1/**", async (route) => {
    const request = route.request();
    if (request.method() !== "OPTIONS") {
      const headers = await request.allHeaders();
      const profile = ["GET", "HEAD"].includes(request.method())
        ? "accept-profile"
        : "content-profile";
      expect(headers[profile], `${request.method()} must use prm`).toBe("prm");
      restRequests++;
    }
    await route.continue();
  });
  await page.goto("/");
  await expect(page).toHaveTitle(/Atomic CRM|Sovereign PRM/);
  await page.getByLabel("Email").fill("john@doe.com");
  await page.getByLabel("Password").fill("password");
  await page.getByRole("button", { name: "Sign in", exact: true }).click();
  await expect(
    page
      .getByRole("main", { name: "Relationship workspace" })
      .getByRole("heading", { name: "Sovereign PRM", exact: true }),
  ).toBeVisible();
  await page.screenshot({
    path: testInfo.outputPath("prm-walkthrough.png"),
    fullPage: true,
  });
  await menu.goToContacts();
  if (isMobile) {
    await page
      .getByRole("button", { name: "New Contact", exact: true })
      .click();
  } else {
    await page
      .getByRole("link", { name: "Create contact", exact: true })
      .click();
  }
  await page.getByLabel("First name").fill("Synthetic");
  await page.getByLabel("Last name").fill("Walkthrough");
  await page.getByRole("button", { name: "Save", exact: true }).click();
  if (!isMobile) await dismissToast("Element created");
  await expect(page.locator(isMobile ? "h2" : "h5")).toHaveText(
    "Synthetic Walkthrough",
  );
  expect(restRequests).toBeGreaterThan(0);
});
