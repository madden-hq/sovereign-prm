import type { RaRecord } from "ra-core";
export type Row = RaRecord & Record<string, unknown>;
export type Query = {
  data?: Row[];
  total?: number;
  pageInfo?: { hasNextPage?: boolean };
  isPending: boolean;
  isFetching?: boolean;
  error: unknown;
};
export const text = (value: unknown): string =>
  typeof value === "string" ? value : "";
export const sameId = (a: unknown, b: unknown) =>
  (typeof a === "number" || typeof a === "string") &&
  (typeof b === "number" || typeof b === "string") &&
  String(a) === String(b);
export const ready = (q: Query) => !q.isPending && !q.isFetching && !q.error;
export const complete = (q: Query) =>
  ready(q) &&
  !q.pageInfo?.hasNextPage &&
  (q.total == null || q.total <= (q.data?.length ?? 0));
export const personName = (row?: Row) =>
  row
    ? [text(row.first_name), text(row.last_name)].filter(Boolean).join(" ") ||
      "Unnamed person"
    : "Unknown person";
export const nameFor = (rows: Row[], id: unknown) =>
  personName(rows.find((row) => sameId(row.id, id)));
export function publicSource(row: Row) {
  if (row.source_badge !== "public_source" || !text(row.public_excerpt).trim())
    return null;
  try {
    const url = new URL(text(row.source_uri));
    if (url.protocol !== "https:" || url.username || url.password) return null;
    return { href: url.href, excerpt: text(row.public_excerpt).slice(0, 280) };
  } catch {
    return null;
  }
}
export function route(row: Row) {
  const ids = row.ordered_contact_ids;
  const types = row.ordered_edge_types;
  if (
    !Array.isArray(ids) ||
    !Array.isArray(types) ||
    ids.length < 2 ||
    ids.length > 4 ||
    types.length !== ids.length - 1 ||
    !ids.every(
      (id) =>
        typeof id === "number" || (typeof id === "string" && /^\d+$/.test(id)),
    ) ||
    !types.every((type) => typeof type === "string") ||
    !sameId(ids.at(-1), row.target_contact_id) ||
    !sameId(ids[1], row.primary_connector_id)
  )
    return null;
  return { ids: ids as (string | number)[], types: types as string[] };
}
export const pathSignature = (row: Row) =>
  JSON.stringify([row.ordered_contact_ids, row.ordered_edge_types]);
export function isDismissed(path: Row, dismissals: Row[]) {
  return dismissals.some((d) => {
    if (!sameId(d.target_contact_id, path.target_contact_id)) return false;
    try {
      return (
        JSON.stringify(JSON.parse(text(d.path_signature))) ===
        pathSignature(path)
      );
    } catch {
      return false;
    }
  });
}
const symmetric = new Set([
  "co_founder",
  "board",
  "co_invested",
  "colleague",
  "meeting_coattend",
  "alumni",
  "military",
  "email_cc",
]);
export function verifiedEdge(
  a: unknown,
  b: unknown,
  type: string,
  relationships: Row[],
) {
  return relationships.some(
    (r) =>
      r.verified === true &&
      r.edge_type === type &&
      ((sameId(r.source_contact_id, a) && sameId(r.target_contact_id, b)) ||
        (symmetric.has(type) &&
          sameId(r.source_contact_id, b) &&
          sameId(r.target_contact_id, a))),
  );
}
export const edgeLabel = (type: string) =>
  ({
    co_founder: "Co-founders",
    board: "Board connection",
    intro_confirmed: "Confirmed introduction",
    co_invested: "Co-investors",
    colleague: "Colleagues",
    meeting_coattend: "Shared meeting",
    alumni: "Alumni",
    military: "Military connection",
    email_cc: "Shared correspondence",
  })[type] ?? "Relationship";
export function hubGroups(paths: Row[]) {
  const groups = new Map<string, Row[]>();
  for (const path of paths) {
    if (
      !route(path) ||
      sameId(path.primary_connector_id, path.target_contact_id)
    )
      continue;
    const key = String(path.primary_connector_id);
    const targets = groups.get(key) ?? [];
    if (
      !targets.some((p) => sameId(p.target_contact_id, path.target_contact_id))
    )
      targets.push(path);
    groups.set(key, targets);
  }
  return groups;
}
