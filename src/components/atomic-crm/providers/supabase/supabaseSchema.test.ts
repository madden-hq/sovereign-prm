import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import type { DataProvider } from "ra-core";
import { getDataProvider } from "./dataProvider";
import { getSupabaseClient } from "./supabase";

vi.hoisted(() => {
  window._atomicCrmConfig = {
    supabaseUrl: "https://prm.invalid",
    supabasePublishableKey: "synthetic-key",
  };
});

let rejectSchema = false;
const requests: { url: string; method: string; headers: Headers }[] = [];
const fetchMock = vi.fn(
  async (input: RequestInfo | URL, init?: RequestInit) => {
    const url = String(input);
    // Every request is intercepted. Any unexpected destination fails the test.
    expect(url.startsWith("https://prm.invalid/rest/v1/")).toBe(true);
    requests.push({
      url,
      method: init?.method ?? "GET",
      headers: new Headers(init?.headers),
    });
    if (rejectSchema) {
      return new Response(
        JSON.stringify({ code: "PGRST106", message: "Schema not exposed" }),
        { status: 406, headers: { "Content-Type": "application/json" } },
      );
    }
    const body = url.endsWith("/rest/v1/")
      ? { swagger: "2.0", definitions: {} }
      : [{ id: 1, first_name: "Synthetic" }];
    return new Response(JSON.stringify(body), {
      status: 200,
      headers: {
        "Content-Type": "application/json",
        "Content-Range": "0-0/1",
      },
    });
  },
);

beforeEach(() => {
  rejectSchema = false;
  requests.length = 0;
  fetchMock.mockClear();
  vi.stubGlobal("fetch", fetchMock);
});
afterEach(() => vi.unstubAllGlobals());

const expectProfile = (method: string, header: string) => {
  expect(requests).toHaveLength(1);
  expect(requests[0].method).toBe(method);
  expect(requests[0].headers.get(header)).toBe("prm");
};

describe("PRM database request isolation", () => {
  it("sends SDK reads to prm", async () => {
    const result = await getSupabaseClient().from("contacts").select();
    expect(result.error).toBeNull();
    expectProfile("GET", "Accept-Profile");
  });

  it("sends SDK writes to prm", async () => {
    const result = await getSupabaseClient()
      .from("contacts")
      .insert({ first_name: "Synthetic" });
    expect(result.error).toBeNull();
    expectProfile("POST", "Content-Profile");
  });

  it("sends SDK RPC calls to prm", async () => {
    const result = await getSupabaseClient().rpc("synthetic_rpc", {});
    expect(result.error).toBeNull();
    expectProfile("POST", "Content-Profile");
  });

  it("sends CRM REST reads to prm", async () => {
    await getDataProvider().getList("contacts", {
      pagination: { page: 1, perPage: 10 },
      sort: { field: "id", order: "ASC" },
      filter: {},
    });
    expectProfile("GET", "Accept-Profile");
  });

  it("fetches only family and friends from the non-Engine contact table", async () => {
    await getDataProvider().getList("personal_contacts", {
      pagination: { page: 1, perPage: 100 },
      sort: { field: "last_name", order: "ASC" },
      filter: { "classification@in": ["professional"] },
    });
    expectProfile("GET", "Accept-Profile");
    const url = new URL(requests[0].url);
    expect(url.pathname).toBe("/rest/v1/contacts");
    expect(url.searchParams.get("classification")).toBe("in.(family,friend)");
    expect(url.search).not.toMatch(/engine|computed|dedupe/);
  });

  it("sends CRM REST writes to prm", async () => {
    await getDataProvider().create("contacts", {
      data: { first_name: "Synthetic" },
    });
    expectProfile("POST", "Content-Profile");
  });

  it("returns SDK schema errors without retrying public", async () => {
    rejectSchema = true;
    const result = await getSupabaseClient().from("contacts").select();
    expect(result.error?.code).toBe("PGRST106");
    expectProfile("GET", "Accept-Profile");
  });

  it("returns CRM schema errors without retrying public", async () => {
    rejectSchema = true;
    await expect(
      getDataProvider().getList("contacts", {
        pagination: { page: 1, perPage: 10 },
        sort: { field: "id", order: "ASC" },
        filter: {},
      }),
    ).rejects.toMatchObject({ status: 406 });
    expectProfile("GET", "Accept-Profile");
  });

  it("scopes the inherited OpenAPI helper to prm", async () => {
    await (getDataProvider() as DataProvider).getSchema();
    expectProfile("GET", "Accept-Profile");
  });

  it("prevents raw REST helpers from restoring public profiles", async () => {
    await (getDataProvider() as DataProvider).supabaseClient("contacts", {
      headers: new Headers({
        "Accept-Profile": "public",
        "Content-Profile": "public",
      }),
    });
    expectProfile("GET", "Accept-Profile");
    expect(requests[0].headers.get("Content-Profile")).toBe("prm");
  });
});
