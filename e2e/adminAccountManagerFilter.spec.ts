import { createClient } from "@supabase/supabase-js";
import { expect, test } from "./fixtures";

test("editable administrator metadata cannot grant PRM access", async ({
  page,
  createUser,
}) => {
  const credentials = {
    email: "unrelated@prm.example",
    password: "synthetic-password",
  };
  await createUser(credentials);
  const sdk = createClient(
    process.env.VITE_SUPABASE_URL!,
    process.env.VITE_SB_PUBLISHABLE_KEY!,
    {
      db: { schema: "prm" },
      auth: { persistSession: false, autoRefreshToken: false },
    },
  );
  const signedIn = await sdk.auth.signInWithPassword(credentials);
  expect(signedIn.error).toBeNull();
  const updated = await sdk.auth.updateUser({
    data: { administrator: true, capability: "pat" },
  });
  expect(updated.error).toBeNull();
  expect(updated.data.user?.user_metadata.administrator).toBe(true);
  await page.goto("/");
  await page.getByLabel("Email").fill(credentials.email);
  await page.getByLabel("Password").fill(credentials.password);
  await page.getByRole("button", { name: "Sign in", exact: true }).click();
  await expect(
    page.getByText("Access denied. Sign in with the trusted PRM account."),
  ).toBeVisible();
  await page.goto("/#/contacts");
  await expect(
    page.getByRole("button", { name: "Sign in", exact: true }),
  ).toBeVisible();
  await expect(
    page.getByRole("link", { name: "Contacts", exact: true }),
  ).toBeHidden();
  await expect(page).not.toHaveURL(/#\/contacts/);
});

test("provisioned Pat sees contacts without account creation", async ({
  page,
  createSales,
  createCompany,
  createContact,
  menu,
}) => {
  const pat = await createSales({
    email: "john@doe.com",
    password: "password",
    first_name: "John",
    last_name: "Doe",
  });
  const company = await createCompany({
    name: "Synthetic Corp",
    salesId: pat.id,
  });
  await createContact({
    first_name: "Ada",
    last_name: "Lovelace",
    company_id: company.id,
    sales_id: pat.id,
  });
  await page.goto("/");
  await page.getByLabel("Email").fill("john@doe.com");
  await page.getByLabel("Password").fill("password");
  await page.getByRole("button", { name: "Sign in", exact: true }).click();
  await menu.goToContacts();
  await expect(page.getByText("Ada Lovelace")).toBeVisible();
  await page.goto("/#/sales");
  await page.waitForLoadState("networkidle");
  await expect(
    page.getByRole("link", { name: /New user|Create account/i }),
  ).toBeHidden();
  await expect(
    page.getByRole("button", { name: /New user|Create account/i }),
  ).toBeHidden();
});
