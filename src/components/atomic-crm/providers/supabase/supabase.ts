import type { SupabaseClient } from "@supabase/supabase-js";
import { createClient } from "@supabase/supabase-js";
import { config } from "../../root/config";

let supabaseClient: SupabaseClient<any, any, any> | null = null;

export const getSupabaseClient = () => {
  if (!supabaseClient) {
    supabaseClient = createClient(
      config.supabaseUrl!,
      config.supabasePublishableKey!,
      {
        db: { schema: "prm" },
        global: {
          headers: {
            "Accept-Profile": "prm",
            "Content-Profile": "prm",
          },
        },
      },
    );
  }
  return supabaseClient;
};
