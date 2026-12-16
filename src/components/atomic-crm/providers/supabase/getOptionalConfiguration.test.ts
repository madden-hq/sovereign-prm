import type { DataProvider } from "ra-core";
import { describe, expect, it, vi } from "vitest";
import { getOptionalConfiguration } from "./getOptionalConfiguration";

describe("optional PRM configuration", () => {
  it("uses a filtered collection so a missing row does not request singular JSON", async () => {
    const getList = vi.fn().mockResolvedValue({ data: [], total: 0 });
    const provider = { getList } as unknown as DataProvider;
    expect(await getOptionalConfiguration(provider)).toEqual({});
    expect(getList).toHaveBeenCalledWith("configuration", {
      filter: { id: 1 },
      pagination: { page: 1, perPage: 1 },
      sort: { field: "id", order: "ASC" },
    });
  });

  it("preserves configured values", async () => {
    const config = { title: "Sovereign PRM" };
    const provider = {
      getList: vi
        .fn()
        .mockResolvedValue({ data: [{ id: 1, config }], total: 1 }),
    } as unknown as DataProvider;
    expect(await getOptionalConfiguration(provider)).toBe(config);
  });

  it("propagates failures instead of masking permission or service errors", async () => {
    const failure = new Error("session expired");
    const provider = {
      getList: vi.fn().mockRejectedValue(failure),
    } as unknown as DataProvider;
    await expect(getOptionalConfiguration(provider)).rejects.toBe(failure);
  });
});
