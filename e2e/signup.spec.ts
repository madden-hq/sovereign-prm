import { createClient } from "@supabase/supabase-js";
import { test, expect } from "./fixtures";

test("SDK signup is denied with an empty PRM registry", async () => {
  const sdk = createClient(
    process.env.VITE_SUPABASE_URL!,
    process.env.VITE_SB_PUBLISHABLE_KEY!,
    {
      db: { schema: "prm" },
      auth: { persistSession: false, autoRefreshToken: false },
    },
  );
  const { data, error } = await sdk.auth.signUp({
    email: "signup-denied@prm.example",
    password: "synthetic-password",
  });
  expect(error).not.toBeNull();
  expect(error?.code).toBe("signup_disabled");
  expect(data.user).toBeNull();
  expect(data.session).toBeNull();
});

test("Pat cannot access signup or administrator creation", async ({
  page,
  createSales,
}) => {
  await createSales({
    email: "john@doe.com",
    password: "password",
    first_name: "John",
    last_name: "Doe",
  });
  await page.goto("/");
  await page.getByLabel("Email").fill("john@doe.com");
  await page.getByLabel("Password").fill("password");
  await page.getByRole("button", { name: "Sign in", exact: true }).click();
  await expect(
    page.getByRole("link", { name: "Dashboard", exact: true }),
  ).toBeVisible();
  for (const route of ["/#/sign-up", "/#/sales"]) {
    await page.goto(route);
    await page.waitForLoadState("networkidle");
    await expect(
      page.getByRole("button", { name: /Create account|New user|Sign up/i }),
    ).toBeHidden();
    await expect(
      page.getByRole("link", { name: /Create account|New user|Sign up/i }),
    ).toBeHidden();
    await expect(page.getByLabel("First name")).toBeHidden();
    await expect(page.getByLabel("Password", { exact: true })).toBeHidden();
  }
});
