import { useState } from "react";
import { useGetList } from "ra-core";
import { QueryState } from "./shared";
import {
  complete,
  hubGroups,
  isDismissed,
  nameFor,
  ready,
  route,
  sameId,
  verifiedEdge,
  type Row,
} from "./model";
export function Hubs({
  people,
  search,
  open,
}: {
  people: Row[];
  search: string;
  open: (id: string) => void;
}) {
  // Separate cross-target query. Never repurpose a selected target's five paths.
  const paths = useGetList<Row>("computed_warm_paths_summary", {
    pagination: { page: 1, perPage: 200 },
    sort: { field: "path_rank", order: "ASC" },
  });
  const dismissed = useGetList<Row>("dismissed_paths", {
    pagination: { page: 1, perPage: 1000 },
  });
  const relationships = useGetList<Row>("relationships", {
    pagination: { page: 1, perPage: 1000 },
  });
  const [connector, setConnector] = useState("");
  const groups = hubGroups(
    ready(paths) && complete(dismissed)
      ? (paths.data?.filter((p) => !isDismissed(p, dismissed.data ?? [])) ?? [])
      : [],
  );
  const connectors = [...groups.keys()].filter((id) =>
    nameFor(people, id).toLowerCase().includes(search.toLowerCase()),
  );
  const targets = connectors.includes(connector)
    ? groups.get(connector)
    : undefined;
  return (
    <div className="prm-split">
      <aside aria-label="Connectors">
        <h2>Hubs</h2>
        <QueryState query={paths} empty="No connectors available." />
        <QueryState query={dismissed} empty="" requireComplete />
        <ul className="prm-people">
          {connectors.map((id) => (
            <li key={id}>
              <button
                aria-current={connector === id ? "true" : undefined}
                onClick={() => setConnector(id)}
              >
                {nameFor(people, id)}
                <small>{groups.get(id)?.length} loaded targets</small>
              </button>
            </li>
          ))}
        </ul>
        {ready(paths) &&
          complete(dismissed) &&
          !!paths.data?.length &&
          !connectors.length && <p>No connectors match this view.</p>}
      </aside>
      <article aria-label="Connector targets">
        <h2>
          {targets ? nameFor(people, connector) : "People who open doors"}
        </h2>
        <p className="prm-muted">
          Showing unique targets from up to 200 loaded routes. Coverage may be
          incomplete.
        </p>
        {targets ? (
          <>
            <h3>Target contacts</h3>
            <ul className="prm-fanout">
              {targets.map((p) => {
                const ordered = route(p)!;
                const verified =
                  ready(relationships) &&
                  ordered.types
                    .slice(1)
                    .every((type, i) =>
                      verifiedEdge(
                        ordered.ids[i + 1],
                        ordered.ids[i + 2],
                        type,
                        relationships.data ?? [],
                      ),
                    );
                const loaded = people.some((person) =>
                  sameId(person.id, p.target_contact_id),
                );
                return (
                  <li
                    key={String(p.target_contact_id)}
                    data-verified={verified}
                  >
                    {ordered.ids.length > 3 && (
                      <small>
                        Via{" "}
                        {ordered.ids
                          .slice(2, -1)
                          .map((id) => nameFor(people, id))
                          .join(", ")}
                      </small>
                    )}
                    {loaded ? (
                      <button onClick={() => open(String(p.target_contact_id))}>
                        {nameFor(people, p.target_contact_id)}
                      </button>
                    ) : (
                      <p>Target details are outside the loaded contacts.</p>
                    )}
                    <small>
                      {verified
                        ? "Verified route ties"
                        : "Route ties unverified"}
                    </small>
                  </li>
                );
              })}
            </ul>
            <p className="prm-muted">
              Branches represent ordered routes from this connector. Solid
              branches have verified ties for every remaining step; dashed
              branches include unverified ties. Open a person's Intro Paths to
              inspect the full route.
            </p>
          </>
        ) : (
          <p>Choose a connector to explore their target contacts.</p>
        )}
      </article>
    </div>
  );
}
