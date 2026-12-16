import type { DataProvider } from "ra-core";
import type { ConfigurationContextValue } from "../../root/ConfigurationContext";

/** Missing optional configuration is a valid empty collection, not an HTTP 406. */
export const getOptionalConfiguration = async (
  dataProvider: DataProvider,
): Promise<ConfigurationContextValue> => {
  const { data } = await dataProvider.getList("configuration", {
    filter: { id: 1 },
    pagination: { page: 1, perPage: 1 },
    sort: { field: "id", order: "ASC" },
  });
  return (data[0]?.config as ConfigurationContextValue) ?? {};
};
