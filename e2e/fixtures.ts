import { test as base, expect, type Page } from "@playwright/test";
import {
  createClient,
  type SupabaseClient,
  type User,
} from "@supabase/supabase-js";
import { execFileSync } from "node:child_process";

// This module is exclusively for the hosted CI synthetic Supabase stack.
const endpoint = process.env.VITE_SUPABASE_URL;
if (
  process.env.CI !== "true" ||
  process.env.GITHUB_ACTIONS !== "true" ||
  !endpoint ||
  !["http://127.0.0.1:54341", "http://localhost:54341"].includes(
    new URL(endpoint).origin,
  ) ||
  !["", "/"].includes(new URL(endpoint).pathname) ||
  new URL(endpoint).username ||
  new URL(endpoint).password ||
  new URL(endpoint).search ||
  new URL(endpoint).hash
) {
  throw new Error(
    "PRM fixtures require hosted CI and the synthetic local endpoint",
  );
}

const syntheticURL = "postgres://postgres:postgres@127.0.0.1:54342/postgres";
const adminSupabase = createClient(endpoint, process.env.SERVICE_ROLE_KEY!, {
  auth: { autoRefreshToken: false, persistSession: false },
});
const syntheticUsers = new Map<string, { password: string; user: User }>();
let patClient: SupabaseClient | undefined;
let patProvisioned = false;

function ownerSql(sql: string): string {
  return execFileSync(
    "psql",
    [
      "--no-psqlrc",
      "--set",
      "ON_ERROR_STOP=1",
      "--tuples-only",
      "--no-align",
      "--dbname",
      syntheticURL,
      "--command",
      sql,
    ],
    { timeout: 15000, encoding: "utf8" },
  ).trim();
}

// Only declared synthetic fixture strings may be interpolated into owner SQL.
function quote(value: string): string {
  if (typeof value !== "string" || value.includes("\0")) {
    throw new Error("Invalid synthetic string");
  }
  return "E'" + value.replaceAll("\\", "\\\\").replaceAll("'", "''") + "'";
}
function uuid(value: string): string {
  if (
    !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(
      value,
    )
  ) {
    throw new Error("Invalid fixture UUID");
  }
  return quote(value) + "::uuid";
}
function id(value: string | number): string | number {
  if (
    !/^[1-9][0-9]*$/.test(String(value)) ||
    (typeof value === "number" && !Number.isSafeInteger(value))
  ) {
    throw new Error("Invalid fixture ID");
  }
  return value;
}
function client(): SupabaseClient {
  if (!patClient) throw new Error("Create the trusted Pat fixture first");
  return patClient;
}

async function resetDb() {
  ownerSql(`TRUNCATE TABLE prm.tasks, prm.contact_notes, prm.deal_notes,
    prm.deals, prm.contacts, prm.companies, prm.tags,
    prm.contact_engine_state, prm.company_engine_state, prm.relationships,
    prm.computed_warm_paths, prm.pitch_atoms, prm.computed_pitch_resonance,
    prm.dedupe_candidates, prm.dedupe_decisions, prm.dismissed_paths,
    prm.configuration, prm.sales,
    prm.trusted_identities RESTART IDENTITY CASCADE;`);
  patClient = undefined;
  patProvisioned = false;
}

async function createUser({
  email,
  password,
}: {
  email: string;
  password: string;
}) {
  const cached = syntheticUsers.get(email);
  if (cached) {
    if (cached.password !== password)
      throw new Error("Synthetic fixture password mismatch");
    return cached.user;
  }
  // A failed Playwright test restarts its worker, losing the in-memory cache.
  // Reuse only users explicitly created by this hosted-local fixture. Never
  // clear the shared Auth tables or adopt an unmarked account.
  const existing = await adminSupabase.auth.admin.listUsers({ perPage: 1000 });
  if (existing.error) throw existing.error;
  if (existing.data.users.length >= 1000)
    throw new Error(
      "Synthetic user inventory exceeded its bounded fixture size",
    );
  const reusable = existing.data.users.find((user) => user.email === email);
  if (reusable) {
    if (reusable.app_metadata.prm_ci_fixture !== true)
      throw new Error("Refusing an unmarked existing synthetic account");
    syntheticUsers.set(email, { password, user: reusable });
    return reusable;
  }
  const declaredUserId = crypto.randomUUID();
  const { data, error } = await adminSupabase.auth.admin.createUser({
    id: declaredUserId,
    email,
    password,
    email_confirm: true,
    app_metadata: { prm_ci_fixture: true },
  });
  if (error) throw error;
  if (!data.user || data.user.id !== declaredUserId) {
    throw new Error("Synthetic user creation returned an unexpected identity");
  }
  syntheticUsers.set(email, { password, user: data.user });
  return data.user;
}

async function createSales({
  first_name,
  last_name,
  email,
  password,
}: {
  first_name: string;
  last_name: string;
  email: string;
  password: string;
  administrator?: boolean;
}) {
  if (patProvisioned)
    throw new Error("Only one trusted Pat fixture is allowed per test");
  patProvisioned = true;
  const user = await createUser({ email, password });
  const profile = JSON.parse(
    ownerSql(`BEGIN;
    INSERT INTO prm.trusted_identities (user_id, capability)
      VALUES (${uuid(user.id)}, 'pat');
    WITH profile AS (
      INSERT INTO prm.sales (user_id, first_name, last_name, email)
      VALUES (${uuid(user.id)}, ${quote(first_name)}, ${quote(last_name)}, ${quote(email)})
      RETURNING *
    ) SELECT row_to_json(profile) FROM profile;
    INSERT INTO prm.configuration (id, config) VALUES (1, '{}'::jsonb);
    COMMIT;`)
      .split("\n")
      .find((line) => line.startsWith("{"))!,
  );
  const signedIn = createClient(
    endpoint!,
    process.env.VITE_SB_PUBLISHABLE_KEY!,
    {
      db: { schema: "prm" },
      auth: { autoRefreshToken: false, persistSession: false },
    },
  );
  const { error } = await signedIn.auth.signInWithPassword({ email, password });
  if (error) throw error;
  patClient = signedIn;
  return profile;
}

async function createNotes({
  contactId,
  notes,
}: {
  contactId: string | number;
  salesId: string | number;
  notes: { text: string; date?: string; status?: "cold" | "warm" | "hot" }[];
}) {
  if (notes.length === 0) return;
  const { error } = await client()
    .from("contact_notes")
    .insert(
      notes.map(({ text, status = "cold" }) => ({
        contact_id: id(contactId),
        text,
        status,
      })),
    )
    .select("id");
  if (error) throw error;
}

async function createCompany({
  name,
}: {
  name: string;
  salesId: string | number;
}) {
  const { data, error } = await client()
    .from("companies")
    .insert({ name })
    .select("id")
    .single();
  if (error) throw error;
  return data;
}

async function createContact({
  first_name,
  last_name,
  title = "",
  company_id = null,
  sales_id,
  notes = [],
}: {
  first_name: string;
  last_name: string;
  title?: string;
  company_id?: string | number | null;
  sales_id: string | number;
  notes?: { text: string; date?: string; status?: "cold" | "warm" | "hot" }[];
}) {
  const { data, error } = await client()
    .from("contacts")
    .insert({
      first_name,
      last_name,
      title,
      company_id: company_id === null ? null : id(company_id),
      has_newsletter: false,
      tags: [],
      gender: "unknown",
      status: "cold",
      background: "",
      email_jsonb: [],
      phone_jsonb: [],
    })
    .select("id")
    .single();
  if (error) throw error;
  await createNotes({ contactId: data.id, salesId: sales_id, notes });
  return data;
}

// Both the desktop sidebar and the mobile bottom bar expose navigation as links,
// so they are announced as links on every viewport.
const getMenuMethod = ({ page }: { page: Page }) => ({
  goToDashboard: async () => {
    await page.getByRole("link", { name: "Dashboard" }).click();
    await page.waitForLoadState("networkidle");
  },
  goToContacts: async () => {
    await page.getByRole("link", { name: "Contacts" }).click();
    await page.waitForLoadState("networkidle");
  },
});

const dismissToast = async (page: Page, content: string) => {
  await expect(page.getByText(content)).toBeVisible();
  await page.getByLabel("Close toast").first().click();
  // Since we are in optimistic UI, dismissing the toast trigger the request to the api linked to the toast message
  await page.waitForLoadState("networkidle");
};

export const test = base.extend<{
  resetDb: void;
  createUser: typeof createUser;
  createSales: typeof createSales;
  createCompany: typeof createCompany;
  createContact: typeof createContact;
  createNotes: typeof createNotes;
  menu: ReturnType<typeof getMenuMethod>;
  dismissToast: (content: string) => Promise<void>;
}>({
  resetDb: [
    // The first argument to a Playwright fixture function must use object destructuring ({}) — _ is not allowed.
    // Playwright uses this to statically analyze which fixtures are requested.
    // eslint-disable-next-line no-empty-pattern
    async ({}, use) => {
      await resetDb();
      await use();
    },
    { auto: true },
  ],
  // eslint-disable-next-line no-empty-pattern
  createUser: async ({}, cb) => {
    await cb(createUser);
  },
  // eslint-disable-next-line no-empty-pattern
  createSales: async ({}, cb) => {
    await cb(createSales);
  },
  // eslint-disable-next-line no-empty-pattern
  createCompany: async ({}, cb) => {
    await cb(createCompany);
  },
  // eslint-disable-next-line no-empty-pattern
  createContact: async ({}, cb) => {
    await cb(createContact);
  },
  // eslint-disable-next-line no-empty-pattern
  createNotes: async ({}, cb) => {
    await cb(createNotes);
  },
  menu: async ({ page }, cb) => {
    await cb(getMenuMethod({ page }));
  },
  dismissToast: async ({ page }, cb) => {
    await cb((content: string) => dismissToast(page, content));
  },
});

export { expect };
