import { beforeEach, expect, it, vi } from "vitest";
import { render } from "vitest-browser-react";
import { page, userEvent } from "vitest/browser";
import { MemoryRouter } from "react-router";
import { CoreAdminContext } from "ra-core";
import { PrmWorkspace } from "./PrmWorkspace";
import {
  hubGroups,
  isDismissed,
  publicSource,
  verifiedEdge,
  type Row,
} from "./model";
const { rpc, refresh, queries, create } = vi.hoisted(() => ({
  rpc: vi.fn(),
  refresh: vi.fn(),
  queries: vi.fn(),
  create: vi.fn(),
}));
vi.mock("ra-core", async (original) => ({
  ...(await original<Record<string, unknown>>()),
  useGetList: (resource: string, params: unknown, options: unknown) =>
    queries(resource, params, options),
  useDataProvider: () => ({ create }),
  useRefresh: () => refresh,
}));
vi.mock("../providers/supabase/supabase", () => ({
  getSupabaseClient: () => ({ rpc }),
}));
const people = [
  {
    id: 1,
    first_name: "Alex",
    last_name: "Source",
    classification: "professional",
  },
  {
    id: 2,
    first_name: "Sam",
    last_name: "Connector",
    classification: "professional",
  },
  {
    id: 3,
    first_name: "Robin",
    last_name: "Target",
    classification: "professional",
    background: "Authored context",
  },
];
const path = {
  id: "route-1",
  target_contact_id: 3,
  primary_connector_id: 2,
  ordered_contact_ids: [1, 2, 3],
  ordered_edge_types: ["colleague", "board"],
  path_rank: 1,
};
let rows: Record<string, Row[]>;
function mount(route = "/intelligence") {
  return render(
    <MemoryRouter initialEntries={[route]}>
      <CoreAdminContext
        i18nProvider={{
          translate: (key) => (key === "crm.search.title" ? "Search" : key),
          changeLocale: () => Promise.resolve(),
          getLocale: () => "en",
        }}
      >
        <PrmWorkspace />
      </CoreAdminContext>
    </MemoryRouter>,
  );
}
async function choose(name = "Robin Target") {
  await page.getByRole("button", { name, exact: true }).click();
}
beforeEach(() => {
  rpc.mockReset().mockResolvedValue({ error: null });
  refresh.mockClear();
  create.mockReset().mockResolvedValue({ data: { id: 8 } });
  rows = {
    contacts: people,
    personal_contacts: [
      {
        id: 7,
        first_name: "Taylor",
        last_name: "Friend",
        classification: "friend",
        background: "Met at school",
        cadence_days: 30,
      },
    ],
    computed_warm_paths_summary: [path],
    relationships: [
      {
        id: "rel",
        source_contact_id: 2,
        target_contact_id: 1,
        edge_type: "colleague",
        verified: true,
      },
    ],
    dedupe_candidates: [
      {
        id: "candidate",
        left_contact_id: 1,
        right_contact_id: 3,
        candidate_version: 2,
      },
    ],
  };
  queries.mockImplementation((resource: string) => ({
    data: rows[resource] ?? [],
    total: rows[resource]?.length ?? 0,
    isPending: false,
    error: null,
  }));
});
it("has exactly four calm sections and one mutually exclusive contact panel", async () => {
  await mount();
  await expect(
    page.getByRole("heading", { name: "Sovereign PRM", exact: true }),
  ).toBeVisible();
  for (const name of ["Personal", "Strategic", "Hubs", "Dedupe"])
    await expect
      .element(page.getByRole("button", { name, exact: true }))
      .toBeVisible();
  await choose();
  await expect.element(page.getByRole("tabpanel")).toBeVisible();
  await expect.element(page.getByText("Authored context")).toBeVisible();
  await page.getByRole("tab", { name: "Intro Paths", exact: true }).click();
  expect(document.querySelectorAll('[role="tabpanel"]').length).toBe(1);
  expect(document.body.textContent).not.toContain("Authored context");
  expect(document.querySelectorAll(".prm-route").length).toBe(1);
  await page.getByRole("tab", { name: "Public Intel", exact: true }).click();
  expect(document.querySelector(".prm-route")).toBeNull();
});
it("resets contact, detail view and route on target/search/section changes", async () => {
  await mount();
  await choose();
  await page.getByRole("tab", { name: "Intro Paths" }).click();
  await choose("Alex Source");
  await expect
    .element(page.getByRole("tab", { name: "Brief" }))
    .toHaveAttribute("aria-selected", "true");
  await page.getByRole("searchbox", { name: "Search people" }).fill("no match");
  await expect
    .element(page.getByText("No people match this search."))
    .toBeVisible();
  expect(document.querySelector('[aria-label="Selected contact"]')).toBeNull();
  await page.getByRole("searchbox").fill("");
  expect(document.querySelector('[aria-label="Selected contact"]')).toBeNull();
  await page.getByRole("button", { name: "Personal", exact: true }).click();
  await choose("Taylor Friend friend");
  await page.getByRole("button", { name: "Strategic", exact: true }).click();
  expect(document.querySelector('[aria-label="Selected contact"]')).toBeNull();
});
it("Personal mounts no Engine queries and fetches only selected notes/tasks", async () => {
  await mount();
  await page.getByRole("button", { name: "Personal", exact: true }).click();
  queries.mockClear();
  rows.contact_notes = [
    { id: 11, contact_id: 99, text: "PRIVATE_SENTINEL" },
    { id: 12, contact_id: 7, text: "Authored note" },
  ];
  rows.tasks = [{ id: 13, contact_id: 99, text: "PRIVATE_SENTINEL" }];
  await choose("Taylor Friend friend");
  await expect.element(page.getByText("Authored note")).toBeVisible();
  for (const [resource, params] of queries.mock.calls) {
    expect(["personal_contacts", "contact_notes", "tasks"]).toContain(resource);
    if (resource !== "personal_contacts")
      expect(params.filter).toEqual({ contact_id: 7 });
  }
  for (const tab of ["Intro Paths", "Public Intel", "Brief"])
    await page.getByRole("tab", { name: tab, exact: true }).click();
  expect(document.body.innerHTML).not.toContain("PRIVATE_SENTINEL");
  expect(
    document.querySelector('[aria-label="Last-touch timeline"]')?.textContent,
  ).toBe("No touch history available.");
});
it("Public Intel excludes private, unknown and unsafe citations from the DOM", async () => {
  rows.computed_pitch_resonance = [
    {
      id: 1,
      target_contact_id: 3,
      source_badge: "private_pointer",
      source_uri: "https://private.example/PRIVATE_SENTINEL",
      public_excerpt: "PRIVATE_SENTINEL",
    },
    {
      id: 2,
      target_contact_id: 3,
      source_badge: "unknown",
      source_uri: "https://unknown.example/PRIVATE_SENTINEL",
      public_excerpt: "PRIVATE_SENTINEL",
    },
    {
      id: 3,
      target_contact_id: 3,
      source_badge: "public_source",
      source_uri: "javascript:PRIVATE_SENTINEL",
      public_excerpt: "PRIVATE_SENTINEL",
    },
    {
      id: 4,
      target_contact_id: 99,
      source_badge: "public_source",
      source_uri: "https://example.org",
      public_excerpt: "PRIVATE_SENTINEL",
    },
    {
      id: 5,
      target_contact_id: 3,
      source_badge: "public_source",
      source_uri: "https://example.org/public",
      public_excerpt: "Public fact",
    },
  ];
  await mount();
  await choose();
  await page.getByRole("tab", { name: "Public Intel", exact: true }).click();
  await expect.element(page.getByText("Public fact")).toBeVisible();
  expect(document.body.innerHTML).not.toContain("PRIVATE_SENTINEL");
  expect(
    document.querySelectorAll('a[href="https://example.org/public"]').length,
  ).toBe(1);
  expect(
    publicSource({
      id: 1,
      source_badge: "public_source",
      source_uri: "https://user:password@example.org",
      public_excerpt: "fact",
    }),
  ).toBeNull();
  expect(
    publicSource({
      id: 2,
      source_badge: "public_source",
      source_uri: "https://example.org",
      public_excerpt: "x".repeat(500),
    })?.excerpt.length,
  ).toBe(280);
});
it("renders ordered verified and unknown edges without borrowing another edge type", async () => {
  rows.relationships.push({
    id: "wrong-type",
    source_contact_id: 2,
    target_contact_id: 3,
    edge_type: "alumni",
    verified: true,
  });
  await mount();
  await choose();
  await page.getByRole("tab", { name: "Intro Paths" }).click();
  const route = document.querySelector(".prm-route")!;
  expect(
    [...route.querySelectorAll("li > span")].map((e) => e.textContent),
  ).toEqual(["Alex Source", "Sam Connector", "Robin Target"]);
  expect(route.querySelectorAll('[data-verified="true"]').length).toBe(1);
  await expect
    .element(page.getByText("Board connection · Unverified tie"))
    .toBeVisible();
  expect(
    verifiedEdge(1, 2, "intro_confirmed", [
      {
        id: 1,
        source_contact_id: 2,
        target_contact_id: 1,
        edge_type: "intro_confirmed",
        verified: true,
      },
    ]),
  ).toBe(false);
});
it("Hubs groups unique targets, excludes direct paths and opens target Brief", async () => {
  rows.computed_warm_paths_summary = [
    path,
    { ...path, id: "route-2" },
    {
      ...path,
      id: "direct",
      target_contact_id: 2,
      ordered_contact_ids: [1, 2],
      ordered_edge_types: ["colleague"],
    },
  ];
  await mount();
  await page.getByRole("button", { name: "Hubs", exact: true }).click();
  expect(
    queries.mock.calls.find(
      ([r, p]) => r === "computed_warm_paths_summary" && !p.filter,
    )?.[1].pagination.perPage,
  ).toBe(200);
  await page
    .getByRole("button", { name: "Sam Connector 1 loaded targets" })
    .click();
  await expect.element(page.getByText("Route ties unverified")).toBeVisible();
  await choose();
  await expect
    .element(page.getByRole("tab", { name: "Brief" }))
    .toHaveAttribute("aria-selected", "true");
  expect(hubGroups(rows.computed_warm_paths_summary).get("2")?.length).toBe(1);
});
it("dismisses through the narrow RPC and suppresses persisted signatures", async () => {
  await mount();
  await choose();
  await page.getByRole("tab", { name: "Intro Paths" }).click();
  await page.getByRole("button", { name: "Dismiss path" }).click();
  await expect.element(page.getByText("Path dismissed.")).toBeVisible();
  expect(rpc).toHaveBeenCalledWith("dismiss_path", {
    path_id: "route-1",
    reason: null,
  });
  expect(document.querySelector(".prm-route")).toBeNull();
  rows.dismissed_paths = [
    {
      id: "dismissal",
      target_contact_id: 3,
      path_signature: '[[1, 2, 3], ["colleague", "board"]]',
    },
  ];
  await page.getByRole("tab", { name: "Brief" }).click();
  await page.getByRole("tab", { name: "Intro Paths" }).click();
  expect(document.querySelector(".prm-route")).toBeNull();
  expect(isDismissed(path, rows.dismissed_paths)).toBe(true);
});
it("sanitizes dismissal transport failures and supports retry", async () => {
  rpc.mockResolvedValueOnce({ error: { message: "PRIVATE_SENTINEL" } });
  await mount();
  await choose();
  await page.getByRole("tab", { name: "Intro Paths" }).click();
  await page.getByRole("button", { name: "Dismiss path" }).click();
  await expect
    .element(page.getByText("Unable to dismiss path. Try again."))
    .toBeVisible();
  expect(document.body.innerHTML).not.toContain("PRIVATE_SENTINEL");
  await page.getByRole("button", { name: "Dismiss path" }).click();
  await expect.element(page.getByText("Path dismissed.")).toBeVisible();
  expect(rpc.mock.calls[1]).toEqual(rpc.mock.calls[0]);
});
it("records reversible decisions and reuses version and key after uncertain transport", async () => {
  rpc.mockResolvedValueOnce({ error: { message: "PRIVATE_SENTINEL" } });
  await mount("/dedupe-review");
  await page.getByRole("button", { name: "Link as same person" }).click();
  await expect
    .element(page.getByText("Unable to record decision. Try again."))
    .toBeVisible();
  expect(document.body.innerHTML).not.toContain("PRIVATE_SENTINEL");
  await page.getByRole("button", { name: "Link as same person" }).click();
  await expect
    .element(
      page.getByText(
        "Reversible link recorded. Both contacts remain separate.",
      ),
    )
    .toBeVisible();
  expect(rpc.mock.calls[1]).toEqual(rpc.mock.calls[0]);
  expect(rpc.mock.calls[1][1]).toMatchObject({
    candidate_version: 2,
    decision: "accept",
    note: null,
  });
  expect(refresh).toHaveBeenCalledOnce();
});
it("filters persisted decisions by candidate AND version", async () => {
  rows.dedupe_decisions = [
    { id: "decision", candidate_id: "candidate", candidate_version: 1 },
  ];
  await mount("/dedupe-review");
  await expect
    .element(page.getByRole("button", { name: "Keep separate", exact: true }))
    .toBeVisible();
  rows.dedupe_decisions[0].candidate_version = 2;
  await page.getByRole("searchbox").fill("Robin");
  expect(
    document.querySelector('[aria-label="Contact comparison"]'),
  ).toBeNull();
});
it("preserves the selected Personal key date create contract", async () => {
  await mount();
  await page.getByRole("button", { name: "Personal", exact: true }).click();
  await choose("Taylor Friend friend");
  await page.getByLabelText("Date", { exact: true }).fill("2026-12-28");
  await page.getByLabelText("Reminder").fill("Birthday reminder");
  await page.getByRole("button", { name: "Save key date" }).click();
  await expect.element(page.getByText("Key date saved.")).toBeVisible();
  expect(create).toHaveBeenCalledWith("tasks", {
    data: {
      contact_id: 7,
      type: "birthday",
      text: "Birthday reminder",
      due_date: "2026-12-28T12:00:00.000Z",
    },
  });
});
it.each(["loading", "error", "empty"])(
  "removes stale details on %s and hides raw error payloads",
  async (state) => {
    const screen = await mount();
    await choose();
    queries.mockImplementation((resource: string) => ({
      data:
        resource === "contacts" && state === "empty"
          ? []
          : (rows[resource] ?? []),
      isPending: resource === "contacts" && state === "loading",
      error:
        resource === "contacts" && state === "error"
          ? new Error("PRIVATE_SENTINEL")
          : null,
    }));
    await screen.rerender(
      <MemoryRouter initialEntries={["/intelligence"]}>
        <PrmWorkspace />
      </MemoryRouter>,
    );
    expect(
      document.querySelector('[aria-label="Selected contact"]'),
    ).toBeNull();
    expect(document.body.innerHTML).not.toContain("PRIVATE_SENTINEL");
    if (state === "error")
      await expect.element(page.getByRole("alert")).toBeVisible();
  },
);
it("holds paths closed until dismissal history is complete", async () => {
  queries.mockImplementation((resource: string) => ({
    data: rows[resource] ?? [],
    total:
      resource === "dismissed_paths" ? 1001 : (rows[resource]?.length ?? 0),
    isPending: false,
    error: null,
  }));
  await mount();
  await choose();
  await page.getByRole("tab", { name: "Intro Paths" }).click();
  expect(document.querySelector(".prm-route")).toBeNull();
  await expect
    .element(page.getByText("This view is incomplete. Try again later."))
    .toBeVisible();
});
it("supports semantic arrow-key tabs and mobile without horizontal overflow", async () => {
  await page.viewport(375, 812);
  await mount();
  await expect
    .element(page.getByRole("button", { name: "Search", exact: true }))
    .toBeVisible();
  await page.getByRole("button", { name: "Search", exact: true }).click();
  await expect
    .element(page.getByPlaceholder("crm.search.placeholder"))
    .toBeVisible();
  await userEvent.keyboard("{Escape}");
  await choose();
  const brief = document.querySelector<HTMLButtonElement>('[role="tab"]')!;
  brief.focus();
  brief.dispatchEvent(
    new KeyboardEvent("keydown", { key: "ArrowRight", bubbles: true }),
  );
  await expect
    .element(page.getByRole("tab", { name: "Intro Paths" }))
    .toHaveAttribute("aria-selected", "true");
  expect(document.activeElement?.textContent).toBe("Intro Paths");
  expect(document.documentElement.scrollWidth).toBeLessThanOrEqual(
    window.innerWidth,
  );
  await page.viewport(1280, 800);
});
