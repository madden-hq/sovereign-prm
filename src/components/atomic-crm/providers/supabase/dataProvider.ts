import { supabaseDataProvider } from "ra-supabase-core";
import {
  HttpError,
  withLifecycleCallbacks,
  type DataProvider,
  type GetListParams,
  type Identifier,
  type ResourceCallbacks,
} from "ra-core";
import type {
  ContactNote,
  Deal,
  DealNote,
  RAFile,
  Sale,
  SalesFormData,
  SearchResourceName,
  SearchResult,
  SignUpData,
} from "../../types";
import type { ConfigurationContextValue } from "../../root/ConfigurationContext";
import columnContract from "../../../../../docs/PRM-COLUMN-CONTRACT.json";
import { config } from "../../root/config";
import { getIsInitialized } from "./authProvider";
import { searchDealCategories } from "./searchDealCategories";
import { getSupabaseClient } from "./supabase";

const forbidden = (): never => {
  throw new HttpError("This operation is not permitted in PRM", 403);
};

const patPayload = (
  resource: string,
  data: Record<string, unknown>,
  operation: "insert" | "update",
) => {
  const tables: Record<
    string,
    {
      writer: string;
      columns: {
        name: string;
        writer: string;
        insert: string;
        update: string;
      }[];
    }
  > = columnContract.tables;
  const table = Object.hasOwn(tables, resource) ? tables[resource] : undefined;
  if (
    !table ||
    table.writer !== "pat" ||
    resource === "contact_source_keys" ||
    resource === "contact_activity_metadata" ||
    resource === "dedupe_decisions" ||
    resource === "dismissed_paths"
  ) {
    return forbidden();
  }
  const payload = Object.fromEntries(
    table.columns
      .filter(
        (column) =>
          column.writer === "pat" && column[operation] === "owner_only",
      )
      .filter((column) => Object.hasOwn(data, column.name))
      .map((column) => [column.name, data[column.name]]),
  );
  // Upstream forms represent an emptied multi-value input as null. PRM's
  // reviewed contact contract stores empty JSON arrays instead.
  if (resource === "contacts") {
    for (const column of ["email_jsonb", "phone_jsonb"]) {
      if (Object.hasOwn(payload, column) && payload[column] === null)
        payload[column] = [];
    }
  }
  return payload;
};

const getBaseDataProvider = (): DataProvider => {
  const provider = supabaseDataProvider({
    instanceUrl: config.supabaseUrl!,
    apiKey: config.supabasePublishableKey!,
    supabaseClient: getSupabaseClient(),
    schema: () => "prm",
    sortOrder: "asc,desc.nullslast" as any,
  });
  return {
    ...provider,
    create: (resource, params) =>
      provider.create(resource, {
        ...params,
        data: patPayload(resource, params.data, "insert"),
      }),
    update: (resource, params) =>
      provider.update(resource, {
        ...params,
        data: patPayload(resource, params.data, "update"),
      }),
    updateMany: (resource, params) =>
      provider.updateMany(resource, {
        ...params,
        data: patPayload(resource, params.data, "update"),
      }),
    delete: async () => forbidden(),
    deleteMany: async () => forbidden(),
  } satisfies DataProvider;
};

const processCompanyLogo = async (params: any) => {
  const { logo: _logo, ...data } = params.data;
  return { ...params, data };
};

const processContactAvatar = async <T extends { data: any }>(
  params: T,
): Promise<T> => {
  const { avatar: _avatar, ...data } = params.data;
  return { ...params, data };
};

const getDataProviderWithCustomMethods = () => {
  const baseDataProvider = getBaseDataProvider();

  return {
    ...baseDataProvider,
    async getList(resource: string, params: GetListParams) {
      if (resource === "personal_contacts") {
        // Bypass contacts_summary: Presence must not fetch the Engine join.
        return baseDataProvider.getList("contacts", {
          ...params,
          filter: {
            ...params.filter,
            "classification@in": "(family,friend)",
          },
        });
      }
      if (resource === "companies") {
        return baseDataProvider.getList("companies_summary", params);
      }
      if (resource === "contacts") {
        return baseDataProvider.getList("contacts_summary", params);
      }
      if (resource === "activity_log") {
        const { data, total } = await baseDataProvider.getList(
          "activity_log",
          params,
        );
        // Rename snake_case view columns to camelCase to match Activity type
        return {
          data: data.map((row: any) => ({
            ...row,
            contactNote: row.contact_note ?? undefined,
            dealNote: row.deal_note ?? undefined,
            contact_note: undefined,
            deal_note: undefined,
          })),
          total,
        };
      }

      return baseDataProvider.getList(resource, params);
    },
    async getOne(resource: string, params: any) {
      if (resource === "companies") {
        return baseDataProvider.getOne("companies_summary", params);
      }
      if (resource === "contacts") {
        return baseDataProvider.getOne("contacts_summary", params);
      }

      return baseDataProvider.getOne(resource, params);
    },

    async signUp(
      _data: SignUpData,
    ): Promise<{ id: string; email: string; password: string }> {
      return forbidden();
    },
    async salesCreate(_body: SalesFormData): Promise<Sale> {
      return forbidden();
    },
    async salesUpdate(
      _id: Identifier,
      _data: Partial<Omit<SalesFormData, "password">>,
    ): Promise<Sale> {
      return forbidden();
    },
    async updatePassword(_id: Identifier): Promise<boolean> {
      return forbidden();
    },
    async unarchiveDeal(deal: Deal) {
      // get all deals where stage is the same as the deal to unarchive
      const { data: deals } = await baseDataProvider.getList<Deal>("deals", {
        filter: { stage: deal.stage },
        pagination: { page: 1, perPage: 1000 },
        sort: { field: "index", order: "ASC" },
      });

      // set index for each deal starting from 1, if the deal to unarchive is found, set its index to the last one
      const updatedDeals = deals.map((d, index) => ({
        ...d,
        index: d.id === deal.id ? 0 : index + 1,
        archived_at: d.id === deal.id ? null : d.archived_at,
      }));

      return await Promise.all(
        updatedDeals.map((updatedDeal) =>
          baseDataProvider.update("deals", {
            id: updatedDeal.id,
            data: updatedDeal,
            previousData: deals.find((d) => d.id === updatedDeal.id),
          }),
        ),
      );
    },
    async isInitialized() {
      return getIsInitialized();
    },
    async globalSearch(
      query: string,
      resources: readonly SearchResourceName[],
      maxResults: number,
    ): Promise<SearchResult[]> {
      // The RPC caps the complete response, while the UI budgets each group.
      // Query each distinct allowed resource so notes cannot starve contacts.
      const allowed: SearchResourceName[] = [
        "contacts",
        "companies",
        "deals",
        "tasks",
        "contact_notes",
        "deal_notes",
      ];
      const limit = Math.max(
        1,
        Math.min(Number.isFinite(maxResults) ? Math.trunc(maxResults) : 10, 50),
      );
      const groups = await Promise.all(
        allowed
          .filter((resource) => resources.includes(resource))
          .map(async (resource) => {
            const { data, error, status } = await getSupabaseClient().rpc(
              "global_search",
              { query, resources: [resource], max_results: limit },
            );
            if (error) {
              // Reject the whole search so expired sessions still log out.
              throw new HttpError("Failed to search", status, error);
            }
            return (data ?? []) as SearchResult[];
          }),
      );
      return groups.flat();
    },
    async mergeContacts(
      _sourceId: Identifier,
      _targetId: Identifier,
    ): Promise<void> {
      return forbidden();
    },
    async getConfiguration(): Promise<ConfigurationContextValue> {
      const { data } = await baseDataProvider.getOne("configuration", {
        id: 1,
      });
      return (data?.config as ConfigurationContextValue) ?? {};
    },
    async updateConfiguration(
      _config: ConfigurationContextValue,
    ): Promise<ConfigurationContextValue> {
      return forbidden();
    },
  } satisfies DataProvider;
};

export type CrmDataProvider = ReturnType<
  typeof getDataProviderWithCustomMethods
>;

const processConfigLogo = async (logo: any): Promise<string> => {
  if (typeof logo === "string") return logo;
  if (logo?.rawFile instanceof File) {
    await uploadToBucket(logo);
    return logo.src;
  }
  return logo?.src ?? "";
};

const lifeCycleCallbacks: ResourceCallbacks[] = [
  {
    resource: "configuration",
    beforeUpdate: async (params) => {
      const config = params.data.config;
      if (config) {
        config.lightModeLogo = await processConfigLogo(config.lightModeLogo);
        config.darkModeLogo = await processConfigLogo(config.darkModeLogo);
      }
      return params;
    },
  },
  {
    resource: "contact_notes",
    beforeSave: async (data: ContactNote, _, __) => {
      const { attachments: _attachments, ...payload } = data;
      return payload;
    },
  },
  {
    resource: "deal_notes",
    beforeSave: async (data: DealNote, _, __) => {
      const { attachments: _attachments, ...payload } = data;
      return payload;
    },
  },
  {
    resource: "sales",
    beforeGetList: async (params) => {
      return applyFullTextSearch(["first_name", "last_name"])(params);
    },
    beforeSave: async (data: Sale, _, __) => {
      if (data.avatar) {
        await uploadToBucket(data.avatar);
      }
      return data;
    },
  },
  {
    resource: "contacts",
    beforeGetList: async (params) => {
      return applyFullTextSearch([
        "first_name",
        "last_name",
        "company_name",
        "title",
        "email",
        "phone",
        "background",
      ])(params);
    },
    beforeCreate: processContactAvatar,
    beforeUpdate: processContactAvatar,
  },
  {
    resource: "companies",
    beforeGetList: async (params) => {
      return applyFullTextSearch([
        "name",
        "phone_number",
        "website",
        "zipcode",
        "city",
        "state_abbr",
      ])(params);
    },
    beforeCreate: processCompanyLogo,
    beforeUpdate: async (params) => {
      return await processCompanyLogo(params);
    },
  },
  {
    resource: "contacts_summary",
    beforeGetList: async (params) => {
      return applyFullTextSearch(["first_name", "last_name"])(params);
    },
  },
  {
    resource: "deals",
    beforeGetList: async (params, dataProvider) => {
      return searchDealCategories(
        applyFullTextSearch(["name", "description"])(params),
        params.filter?.q,
        dataProvider,
      );
    },
  },
];

export const getDataProvider = () => {
  if (!window._atomicCrmConfig) {
    throw new Error(
      "config.js is not loaded: index.html must load it before the app. See https://marmelab.com/atomic-crm/doc/developers/upgrade/",
    );
  }
  if (!config.supabaseUrl) {
    throw new Error(
      "Please set the VITE_SUPABASE_URL environment variable (or supabaseUrl in config.js)",
    );
  }
  if (!config.supabasePublishableKey) {
    throw new Error(
      "Please set the VITE_SB_PUBLISHABLE_KEY environment variable (or supabasePublishableKey in config.js)",
    );
  }
  return withLifecycleCallbacks(
    getDataProviderWithCustomMethods(),
    lifeCycleCallbacks,
  ) as CrmDataProvider;
};

const applyFullTextSearch = (columns: string[]) => (params: GetListParams) => {
  if (!params.filter?.q) {
    return params;
  }
  const { q, ...filter } = params.filter;
  return {
    ...params,
    filter: {
      ...filter,
      "@or": columns.reduce((acc, column) => {
        if (column === "email")
          return {
            ...acc,
            [`email_fts@ilike`]: q,
          };
        if (column === "phone")
          return {
            ...acc,
            [`phone_fts@ilike`]: q,
          };
        else
          return {
            ...acc,
            [`${column}@ilike`]: q,
          };
      }, {}),
    },
  };
};

const uploadToBucket = async (_fi: RAFile): Promise<RAFile> => forbidden();
