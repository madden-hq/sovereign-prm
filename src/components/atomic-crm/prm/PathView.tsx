import { useState } from "react";
import { useGetList, useRefresh } from "ra-core";
import { getSupabaseClient } from "../providers/supabase/supabase";
import { QueryState } from "./shared";
import {
  complete,
  edgeLabel,
  isDismissed,
  nameFor,
  pathSignature,
  ready,
  route,
  sameId,
  verifiedEdge,
  type Row,
} from "./model";
export function OrderedRoute({
  path,
  people,
  relationships,
}: {
  path: Row;
  people: Row[];
  relationships: Row[];
}) {
  const ordered = route(path);
  if (!ordered) return <p>Route details are unavailable.</p>;
  return (
    <ol className="prm-route" aria-label="Ordered introduction path">
      {ordered.ids.map((id, i) => {
        const verified =
          i < ordered.types.length &&
          verifiedEdge(id, ordered.ids[i + 1], ordered.types[i], relationships);
        return (
          <li key={`${id}:${i}`} data-verified={verified}>
            <span>{nameFor(people, id)}</span>
            {i < ordered.types.length && (
              <small>
                {edgeLabel(ordered.types[i])} ·{" "}
                {verified ? "Verified tie" : "Unverified tie"}
              </small>
            )}
          </li>
        );
      })}
    </ol>
  );
}
export function PathView({
  target,
  people,
}: {
  target: Row["id"];
  people: Row[];
}) {
  const refresh = useRefresh();
  const paths = useGetList<Row>("computed_warm_paths_summary", {
    pagination: { page: 1, perPage: 5 },
    sort: { field: "path_rank", order: "ASC" },
    filter: { target_contact_id: target },
  });
  const dismissed = useGetList<Row>("dismissed_paths", {
    pagination: { page: 1, perPage: 1000 },
    filter: { target_contact_id: target },
  });
  const relationships = useGetList<Row>("relationships", {
    pagination: { page: 1, perPage: 1000 },
  });
  const [selected, setSelected] = useState("");
  const [hidden, setHidden] = useState(new Set<string>());
  const [message, setMessage] = useState("");
  const [pending, setPending] = useState(false);
  const available =
    ready(paths) && complete(dismissed)
      ? (paths.data?.filter(
          (p) =>
            sameId(p.target_contact_id, target) &&
            route(p) &&
            !isDismissed(p, dismissed.data ?? []) &&
            !hidden.has(pathSignature(p)),
        ) ?? [])
      : [];
  const path = available.find((p) => String(p.id) === selected) ?? available[0];
  async function dismiss(row: Row) {
    if (pending) return;
    setPending(true);
    setMessage("");
    try {
      const { error } = await getSupabaseClient().rpc("dismiss_path", {
        path_id: row.id,
        reason: null,
      });
      if (error) throw error;
      setHidden((old) => new Set([...old, pathSignature(row)]));
      setSelected("");
      setMessage("Path dismissed.");
      refresh();
    } catch {
      setMessage("Unable to dismiss path. Try again.");
    } finally {
      setPending(false);
    }
  }
  return (
    <>
      <h3>Introduction route</h3>
      <QueryState
        query={paths}
        empty="No introduction paths for this person."
      />
      <QueryState query={dismissed} empty="" requireComplete />
      {ready(paths) &&
        complete(dismissed) &&
        !!paths.data?.length &&
        !available.length && (
          <p>No introduction paths remaining for this person.</p>
        )}
      {path && (
        <>
          <label>
            Route
            <select
              value={String(path.id)}
              onChange={(e) => {
                setSelected(e.target.value);
                setMessage("");
              }}
            >
              {available.map((p) => (
                <option key={p.id} value={p.id}>
                  Via {nameFor(people, p.primary_connector_id)} (route{" "}
                  {p.path_rank as number})
                </option>
              ))}
            </select>
          </label>
          <OrderedRoute
            path={path}
            people={people}
            relationships={
              ready(relationships) ? (relationships.data ?? []) : []
            }
          />
          <p className="prm-muted">
            This route follows the recorded order through{" "}
            {nameFor(people, path.primary_connector_id)} to{" "}
            {nameFor(people, target)}. Solid ties have matching verified
            evidence; dashed ties remain unverified.
          </p>
          {!complete(relationships) && (
            <p className="prm-muted">
              Relationship evidence is incomplete; unmatched ties remain
              unverified.
            </p>
          )}
          <button disabled={pending} onClick={() => void dismiss(path)}>
            Dismiss path
          </button>
        </>
      )}
      <p role="status">{message}</p>
    </>
  );
}
