import type { AuthProvider } from "ra-core";
import { supabaseAuthProvider } from "ra-supabase-core";

import { getSupabaseClient } from "./supabase";

const accessDenied = () =>
  Object.assign(
    new Error("Access denied. Sign in with the trusted PRM account."),
    {
      status: 403,
      redirectTo: "/login",
    },
  );

async function requirePat() {
  try {
    const { data, error } = await getSupabaseClient().rpc("current_capability");
    if (error || data !== "pat") {
      throw accessDenied();
    }
  } catch {
    throw accessDenied();
  }
}

const getIdentity = async () => {
  await requirePat();
  const client = getSupabaseClient();
  const { data: dataSession, error: errorSession } =
    await client.auth.getSession();
  const user = dataSession?.session?.user;
  if (errorSession || !user) {
    throw accessDenied();
  }

  // Use the browser SDK schema binding; never authorize from cached sales metadata.
  const { data: sale, error } = await client
    .from("sales")
    .select("id, first_name, last_name")
    .match({ user_id: user.id })
    .single();
  if (error || !sale || typeof sale.id !== "number") {
    throw accessDenied();
  }

  return {
    id: sale.id,
    fullName: `${sale.first_name ?? ""} ${sale.last_name ?? ""}`.trim(),
  };
};

const getBaseAuthProvider = () =>
  supabaseAuthProvider(getSupabaseClient(), { getIdentity });

// Clear legacy auth caches on logout; neither is used for authorization.
const IS_INITIALIZED_CACHE_KEY = "RaStore.auth.is_initialized";
const CURRENT_SALE_CACHE_KEY = "RaStore.auth.current_sale";

function getLocalStorage(): Storage | null {
  if (typeof window !== "undefined" && window.localStorage) {
    return window.localStorage;
  }
  return null;
}

export async function getIsInitialized() {
  // PRM identities are provisioned through controlled bootstrap.
  return true;
}

const writableResources = new Set([
  "contacts",
  "companies",
  "deals",
  "tasks",
  "tags",
  "contact_notes",
  "deal_notes",
]);
const readActions = new Set([
  "list",
  "show",
  "read",
  "getList",
  "getOne",
  "getMany",
  "getManyReference",
]);
const writeActions = new Set(["create", "edit", "update", "updateMany"]);

function clearCache() {
  const storage = getLocalStorage();
  storage?.removeItem(IS_INITIALIZED_CACHE_KEY);
  storage?.removeItem(CURRENT_SALE_CACHE_KEY);
}

export const getAuthProvider = (): AuthProvider => {
  const baseAuthProvider = getBaseAuthProvider();
  return {
    ...baseAuthProvider,
    // PRM authorizes through canAccess/current_capability. The inherited
    // optional permissions query has no permission reader and resets during
    // anonymous logout, repeatedly remounting the redirect before login settles.
    getPermissions: undefined,
    login: async (params) => {
      await baseAuthProvider.login(params);
      try {
        await requirePat();
      } catch (denial) {
        const { error } = await getSupabaseClient().auth.signOut({
          scope: "local",
        });
        if (error) {
          throw error;
        }
        throw denial;
      }
    },
    logout: async () => {
      clearCache();
      // Preserve independent MCP OAuth and other browser sessions.
      const { error } = await getSupabaseClient().auth.signOut({
        scope: "local",
      });
      if (error) {
        throw error;
      }
    },
    checkAuth: async (params) => {
      await baseAuthProvider.checkAuth(params);
      await requirePat();
    },
    canAccess: async ({ resource, action }) => {
      await requirePat();
      if (
        resource === "sales" ||
        resource === "configuration" ||
        action === "delete" ||
        action === "deleteMany"
      ) {
        return false;
      }
      if (readActions.has(action)) {
        return true;
      }
      return writableResources.has(resource) && writeActions.has(action);
    },
    getIdentity,
    getAuthorizationDetails(authorizationId: string) {
      return getSupabaseClient().auth.oauth.getAuthorizationDetails(
        authorizationId,
      );
    },
    approveAuthorization(authorizationId: string) {
      return getSupabaseClient().auth.oauth.approveAuthorization(
        authorizationId,
      );
    },
    denyAuthorization(authorizationId: string) {
      return getSupabaseClient().auth.oauth.denyAuthorization(authorizationId);
    },
  };
};
