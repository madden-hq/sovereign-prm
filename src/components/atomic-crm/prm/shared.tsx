import { useRefresh } from "ra-core";
import type { Query } from "./model";
import { complete, ready } from "./model";
export function QueryState({
  query,
  empty,
  requireComplete = false,
}: {
  query: Query;
  empty: string;
  requireComplete?: boolean;
}) {
  const refresh = useRefresh();
  if (query.error)
    return (
      <p role="alert">
        Unable to load this view.{" "}
        <button onClick={() => refresh()}>Try again</button>
      </p>
    );
  if (!ready(query)) return <p role="status">Loading…</p>;
  if (requireComplete && !complete(query))
    return <p role="status">This view is incomplete. Try again later.</p>;
  if (empty && !query.data?.length) return <p className="prm-muted">{empty}</p>;
  return null;
}
