import { beforeEach, expect, it, vi } from "vitest";
import { render } from "vitest-browser-react";
import { page } from "vitest/browser";
import { MemoryRouter } from "react-router";
import { PrmWorkspace } from "./PrmWorkspace";
const { rpc, refresh, queries } = vi.hoisted(() => ({
  rpc: vi.fn(),
  refresh: vi.fn(),
  queries: vi.fn(),
}));
vi.mock("ra-core", async (importOriginal) => ({
  ...(await importOriginal<Record<string, unknown>>()),
  useGetList: (resource: string, params: unknown, options: unknown) =>
    queries(resource, params, options),
  useDataProvider: () => ({ create: async () => ({ data: { id: 1 } }) }),
  useRefresh: () => refresh,
}));
vi.mock("../providers/supabase/supabase", () => ({
  getSupabaseClient: () => ({ rpc }),
}));
beforeEach(() => {
  rpc.mockReset().mockResolvedValue({ error: null });
  refresh.mockClear();
  queries.mockImplementation((resource: string) => ({
    isPending: false,
    error: null,
    data:
      resource === "contacts"
        ? [
            { id: 1, first_name: "Synthetic", last_name: "Connector" },
            { id: 2, first_name: "Synthetic", last_name: "Target" },
          ]
        : resource === "dedupe_candidates"
          ? [
              {
                id: "00000000-0000-4000-8000-000000000001",
                left_contact_id: 1,
                right_contact_id: 2,
                candidate_version: 1,
                score: 0.98,
              },
            ]
          : [],
  }));
});
it("records a reversible alias decision through the narrow RPC", async () => {
  await render(
    <MemoryRouter>
      <PrmWorkspace />
    </MemoryRouter>,
  );
  await page.getByRole("button", { name: "Accept alias" }).click();
  await expect.poll(() => rpc.mock.calls.length).toBe(1);
  expect(rpc.mock.calls[0][0]).toBe("record_dedupe_decision");
  expect(rpc.mock.calls[0][1]).toMatchObject({
    candidate_version: 1,
    decision: "accept",
    note: null,
  });
  await expect
    .element(
      page.getByText(
        "Alias acceptance recorded. Reversible; contacts remain separate.",
      ),
    )
    .toBeVisible();
  expect(refresh).toHaveBeenCalledOnce();
});
it("reuses the idempotency key after a transport failure", async () => {
  rpc.mockResolvedValueOnce({ error: { message: "Synthetic unavailable" } });
  await render(
    <MemoryRouter>
      <PrmWorkspace />
    </MemoryRouter>,
  );
  await page.getByRole("button", { name: "Accept alias" }).click();
  await expect
    .element(page.getByText("Unable to record: Synthetic unavailable"))
    .toBeVisible();
  await page.getByRole("button", { name: "Accept alias" }).click();
  await expect.poll(() => rpc.mock.calls.length).toBe(2);
  expect(rpc.mock.calls[1][1].idempotency_key).toBe(
    rpc.mock.calls[0][1].idempotency_key,
  );
  expect(refresh).toHaveBeenCalledOnce();
});
it("shows explicit empty states without live or demo fallback", async () => {
  queries.mockReturnValue({ data: [], isPending: false, error: null });
  await render(
    <MemoryRouter>
      <PrmWorkspace />
    </MemoryRouter>,
  );
  await expect
    .element(page.getByText("No professional contacts available."))
    .toBeVisible();
  await expect
    .element(page.getByText("No duplicate candidates to review."))
    .toBeVisible();
  expect(rpc).not.toHaveBeenCalled();
});

it("keeps personal presence separate from Engine-derived queries", async () => {
  queries.mockImplementation((resource: string) => ({
    isPending: false,
    error: null,
    data:
      resource === "personal_contacts"
        ? [
            {
              id: 7,
              first_name: "Synthetic",
              last_name: "Friend",
              classification: "friend",
              background: "Met at school",
              cadence_days: 30,
            },
          ]
        : [],
  }));
  await render(
    <MemoryRouter>
      <PrmWorkspace />
    </MemoryRouter>,
  );
  await page
    .getByRole("button", { name: "Personal Relationships", exact: true })
    .click();
  await expect
    .element(
      page.getByRole("heading", {
        name: "Personal Relationships",
        exact: true,
      }),
    )
    .toBeVisible();
  await expect.element(page.getByText("Met at school")).toBeVisible();
  for (const resource of [
    "contacts_summary",
    "computed_warm_paths_summary",
    "computed_pitch_resonance",
    "dedupe_candidates",
  ]) {
    const call = queries.mock.calls
      .filter((args) => args[0] === resource)
      .at(-1);
    expect(call?.[2]).toMatchObject({ enabled: false });
  }
});
