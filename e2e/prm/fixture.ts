import { testDataProvider } from "ra-core";
import type { Row } from "../../src/components/atomic-crm/prm/model";
export const people: Row[] = [
  {
    id: 1,
    first_name: "Alex",
    last_name: "Rowan",
    title: "Founder",
    classification: "professional",
  },
  {
    id: 2,
    first_name: "Sam",
    last_name: "Rivers",
    title: "Partner",
    classification: "professional",
  },
  {
    id: 3,
    first_name: "Claire",
    last_name: "Sterling",
    title: "General partner",
    classification: "professional",
    background: "Discuss the next partnership conversation.",
    last_seen: "2026-12-01",
    source_at: "2026-12-02",
    computed_at: "2026-12-03",
  },
  {
    id: 7,
    first_name: "Taylor",
    last_name: "Hale",
    classification: "friend",
    background: "Met through the local hiking group.",
    cadence_days: 45,
  },
];
export const paths: Row[] = [
  {
    id: "route-1",
    target_contact_id: 3,
    primary_connector_id: 2,
    ordered_contact_ids: [1, 2, 3],
    ordered_edge_types: ["colleague", "co_invested"],
    path_rank: 1,
  },
  {
    id: "route-2",
    target_contact_id: 3,
    primary_connector_id: 1,
    ordered_contact_ids: [2, 1, 3],
    ordered_edge_types: ["colleague", "board"],
    path_rank: 2,
  },
];
export const calls: { resource: string; filter: unknown }[] = [];
export const rpcCalls: { name: string; args: Record<string, unknown> }[] = [];
export const control = { failRpc: false, listState: "ready" };
const stored = (key: string): Row[] =>
  JSON.parse(localStorage.getItem(`prm-test-${key}`) ?? "[]");
const save = (key: string, rows: Row[]) =>
  localStorage.setItem(`prm-test-${key}`, JSON.stringify(rows));
const rows = (resource: string): Row[] =>
  ({
    contacts: people.filter((c) => c.classification === "professional"),
    personal_contacts: people.filter((c) => c.classification === "friend"),
    contact_notes: [
      { id: 1, contact_id: 7, text: "Ask about the next trail day." },
    ],
    tasks: stored("tasks"),
    computed_warm_paths_summary: paths,
    relationships: [
      {
        id: "r1",
        source_contact_id: 2,
        target_contact_id: 1,
        edge_type: "colleague",
        verified: true,
      },
    ],
    computed_pitch_resonance: [
      {
        id: 1,
        target_contact_id: 3,
        source_badge: "public_source",
        source_uri: "https://example.org/news",
        public_excerpt:
          "A public partnership announcement is available from the source.",
      },
      {
        id: 2,
        target_contact_id: 3,
        source_badge: "private_pointer",
        source_uri: "https://private.example/PRIVATE_SENTINEL",
        public_excerpt: "PRIVATE_SENTINEL",
      },
    ],
    dedupe_candidates: [
      {
        id: "candidate-1",
        left_contact_id: 1,
        right_contact_id: 3,
        candidate_version: 2,
      },
    ],
    dedupe_decisions: stored("decisions"),
    dismissed_paths: stored("dismissals"),
  })[resource] ?? [];
export const provider = testDataProvider({
  getList: async (resource, params) => {
    calls.push({ resource, filter: params.filter });
    if (control.listState === "error") throw new Error("PRIVATE_SENTINEL");
    if (control.listState === "loading")
      await new Promise((resolve) => setTimeout(resolve, 2000));
    let data = control.listState === "empty" ? [] : rows(resource);
    for (const [key, value] of Object.entries(params.filter ?? {})) {
      if (!key.includes("@"))
        data = data.filter((row) => String(row[key]) === String(value));
    }
    return { data: data as never[], total: data.length };
  },
  create: async (resource, params) => {
    const data = { ...params.data, id: Date.now() };
    save(resource, [...stored(resource), data]);
    return { data: data as never };
  },
});
export function getSupabaseClient() {
  return {
    rpc: async (name: string, args: Record<string, unknown>) => {
      rpcCalls.push({ name, args });
      if (control.failRpc) {
        control.failRpc = false;
        return { error: { message: "PRIVATE_SENTINEL" } };
      }
      if (name === "dismiss_path") {
        const p = paths.find((path) => path.id === args.path_id)!;
        save("dismissals", [
          ...stored("dismissals"),
          {
            id: Date.now(),
            target_contact_id: p.target_contact_id,
            path_signature: JSON.stringify([
              p.ordered_contact_ids,
              p.ordered_edge_types,
            ]),
          },
        ]);
      } else if (name === "record_dedupe_decision") {
        save("decisions", [
          ...stored("decisions"),
          { id: Date.now(), ...args },
        ]);
      } else throw new Error("Unexpected synthetic RPC");
      return { error: null };
    },
  };
}
Object.assign(window, { prmTest: { calls, rpcCalls, control } });
