import { beforeEach, describe, expect, it, vi } from "vitest";

import { getDataProvider } from "./dataProvider";
import { cleanupContactForCreate } from "../../contacts/contactModel";
import type { Contact } from "../../types";

const rpc = vi.fn();
const upload = vi.fn();

vi.mock("./supabase", () => ({
  getSupabaseClient: () => ({
    rpc,
    auth: { getSession: async () => ({ data: { session: null } }) },
    storage: {
      from: () => ({
        upload,
        getPublicUrl: (path: string) => ({
          data: { publicUrl: `http://localhost:54321/storage/${path}` },
        }),
      }),
    },
  }),
}));

// Hoisted: config is read once, when the imports above load.
vi.hoisted(() => {
  window._atomicCrmConfig = {
    supabaseUrl: "http://localhost:54321",
    supabasePublishableKey: "test-key",
  };
});

describe("globalSearch", () => {
  beforeEach(() => {
    rpc.mockReset();
  });

  it("keeps an older contact when newer matching notes fill the RPC limit", async () => {
    const rows = [
      ...Array.from({ length: 12 }, (_, i) => ({
        resource: "contact_notes",
        record_id: i + 1,
        title: "Zebulon note",
      })),
      { resource: "contacts", record_id: 1, title: "Zebulon Durand" },
    ];
    rpc.mockImplementation(async (_name, args) => ({
      data: rows
        .filter((row) => args.resources.includes(row.resource))
        .slice(0, args.max_results),
      error: null,
      status: 200,
    }));
    const results = await getDataProvider().globalSearch(
      "zebulon",
      ["contacts", "contact_notes", "contacts"],
      10,
    );
    expect(results.filter((row) => row.resource === "contacts")).toHaveLength(
      1,
    );
    expect(
      results.filter((row) => row.resource === "contact_notes"),
    ).toHaveLength(10);
    expect(rpc).toHaveBeenCalledTimes(2);
  });

  it("bounds every resource request even when the caller asks for more", async () => {
    rpc.mockResolvedValue({ data: [], error: null, status: 200 });
    await getDataProvider().globalSearch(
      "zebulon",
      ["contacts", "contact_notes"],
      500,
    );
    expect(rpc).toHaveBeenCalledTimes(2);
    expect(
      rpc.mock.calls.every(
        ([, args]) => args.max_results === 50 && args.resources.length === 1,
      ),
    ).toBe(true);
  });

  it("rejects with the HTTP status so an expired session logs out", async () => {
    rpc.mockResolvedValue({
      data: null,
      error: { code: "PGRST303", message: "JWT expired" },
      status: 401,
    });

    await expect(
      getDataProvider().globalSearch("acme", ["companies"], 10),
    ).rejects.toMatchObject({ status: 401 });
  });
});

describe("contact avatar", () => {
  const fetchMock = vi.fn();

  beforeEach(() => {
    upload.mockReset().mockResolvedValue({ error: null });
    fetchMock.mockReset().mockImplementation(
      async () =>
        new Response(JSON.stringify([{ id: 1 }]), {
          status: 200,
          headers: { "Content-Type": "application/json" },
        }),
    );
    vi.stubGlobal("fetch", fetchMock);
    return () => vi.unstubAllGlobals();
  });

  // Body of the request that saves the contact through the REST API
  const savedContact = () => {
    const call = fetchMock.mock.calls.find(([url]) =>
      String(url).includes("/rest/v1/contacts"),
    );
    return JSON.parse(call![1].body);
  };

  const pickedPicture = () => ({
    src: "data:image/png;base64,iVBORw0KGgo=",
    title: "ada.png",
    rawFile: new File(["picture"], "ada.png", { type: "image/png" }),
  });

  it.each(["contact_source_keys", "contact_activity_metadata"])(
    "keeps %s outside generic browser writes",
    async (resource) => {
      await expect(
        Promise.resolve().then(() =>
          getDataProvider().create(resource, { data: { contact_id: 1 } }),
        ),
      ).rejects.toMatchObject({ status: 403 });
      expect(fetchMock).not.toHaveBeenCalled();
    },
  );

  it("sends empty contact arrays compatible with the reviewed non-null contract", async () => {
    await getDataProvider().create("contacts", {
      data: cleanupContactForCreate({
        first_name: "Synthetic",
        email_jsonb: [{ email: null, type: null }],
        phone_jsonb: [{ number: null, type: null }],
      } as unknown as Contact),
    });
    expect(savedContact()).toMatchObject({
      first_name: "Synthetic",
      email_jsonb: [],
      phone_jsonb: [],
    });
    expect(upload).not.toHaveBeenCalled();
  });

  it("clears existing contact arrays without sending prohibited null values", async () => {
    await getDataProvider().update("contacts", {
      id: 1,
      data: { email_jsonb: null, phone_jsonb: null },
      previousData: {
        id: 1,
        email_jsonb: [{ email: "synthetic@prm.example" }],
      },
    });
    expect(savedContact()).toEqual({ email_jsonb: [], phone_jsonb: [] });
  });

  it("omits upload fields on creation without touching storage", async () => {
    await getDataProvider().create("contacts", {
      data: { first_name: "Ada", avatar: pickedPicture() },
    });

    expect(upload).not.toHaveBeenCalled();
    expect(savedContact()).toEqual({ first_name: "Ada" });
  });

  it("omits upload fields on updates without touching storage", async () => {
    await getDataProvider().update("contacts", {
      id: 1,
      data: { id: 1, first_name: "Updated", avatar: pickedPicture() },
      previousData: { id: 1 },
    });

    expect(upload).not.toHaveBeenCalled();
    expect(savedContact()).toEqual({ first_name: "Updated" });
  });

  it("omits a remote avatar field without a data mutation", async () => {
    const avatar = { src: "https://www.gravatar.com/avatar/abc?d=404" };

    await getDataProvider().update("contacts", {
      id: 1,
      data: { id: 1, avatar },
      previousData: { id: 1 },
    });

    expect(upload).not.toHaveBeenCalled();
    expect(
      fetchMock.mock.calls.some(([url]) =>
        String(url).includes("/rest/v1/contacts"),
      ),
    ).toBe(false);
  });
});
