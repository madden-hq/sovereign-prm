import { useRef, useState } from "react";
import { useGetList, useRefresh, type RaRecord } from "ra-core";
import { NavLink, useLocation } from "react-router";
import { PresencePanel } from "./PresencePanel";
import { useIsMobile } from "@/hooks/use-mobile";
import { GlobalSearchButton } from "../search/GlobalSearchButton";
import { getSupabaseClient } from "../providers/supabase/supabase";

type Row = RaRecord & Record<string, unknown>;
const label = (value: unknown) => String(value ?? "");
const score = (value: unknown) =>
  typeof value === "number" ? `Score ${value}` : null;
const https = (value: unknown) => {
  if (typeof value !== "string") return undefined;
  try {
    const url = new URL(value);
    return url.protocol === "https:" ? url.href : undefined;
  } catch {
    return undefined;
  }
};
const button =
  "rounded border border-[#346356] px-3 py-2 text-sm text-[#346356] disabled:opacity-50 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-[#346356]";

function QueryState({
  query,
  empty,
}: {
  query: { isPending: boolean; error: unknown; data?: Row[] };
  empty: string;
}) {
  if (query.error)
    return (
      <p role="alert">
        Unable to load:{" "}
        {query.error instanceof Error
          ? query.error.message
          : String(query.error)}
      </p>
    );
  if (query.isPending) return <p role="status">Loading…</p>;
  if (!query.data?.length) return <p className="py-4">{empty}</p>;
  return null;
}

export const PrmWorkspace = () => {
  const isMobile = useIsMobile();
  const [lane, setLane] = useState("strategic");
  const strategic = lane === "strategic";
  const [target, setTarget] = useState("");
  const [pending, setPending] = useState<string | null>(null);
  const [feedback, setFeedback] = useState<Record<string, string>>({});
  const keys = useRef(new Map<string, string>());
  const refresh = useRefresh();
  const location = useLocation();
  const contacts = useGetList<Row>(
    "contacts",
    {
      pagination: { page: 1, perPage: 1000 },
      sort: { field: "last_name", order: "ASC" },
      filter: { classification: "professional" },
    },
    { enabled: strategic },
  );
  const summaries = useGetList<Row>(
    "contacts_summary",
    {
      pagination: { page: 1, perPage: 1000 },
      filter: { classification: "professional" },
    },
    { enabled: strategic },
  );
  const paths = useGetList<Row>(
    "computed_warm_paths_summary",
    {
      pagination: { page: 1, perPage: 5 },
      sort: { field: "path_rank", order: "ASC" },
      filter: { target_contact_id: target },
    },
    { enabled: strategic && !!target },
  );
  const signals = useGetList<Row>(
    "computed_pitch_resonance",
    {
      pagination: { page: 1, perPage: 3 },
      sort: { field: "resonance_rank", order: "ASC" },
      filter: { target_contact_id: target },
    },
    { enabled: strategic && !!target },
  );
  const candidates = useGetList<Row>(
    "dedupe_candidates",
    {
      pagination: { page: 1, perPage: 25 },
      sort: { field: "computed_at", order: "DESC" },
    },
    { enabled: strategic },
  );
  const name = (id: unknown) => {
    const contact = contacts.data?.find((c) => String(c.id) === String(id));
    return contact
      ? [contact.first_name, contact.last_name].filter(Boolean).join(" ") ||
          `Contact #${id}`
      : `Contact #${id}`;
  };
  const summary = summaries.data?.find((c) => String(c.id) === target);
  const act = async (row: Row, decision?: "accept" | "reject") => {
    const item = `${decision ? "candidate" : "path"}:${row.id}`;
    if (pending) return;
    setPending(item);
    try {
      const client = getSupabaseClient();
      if (decision) {
        const key = `${row.id}:${row.candidate_version}:${decision}`;
        if (!keys.current.has(key)) keys.current.set(key, crypto.randomUUID());
        const { error } = await client.rpc("record_dedupe_decision", {
          candidate_id: row.id,
          candidate_version: row.candidate_version,
          decision,
          note: null,
          idempotency_key: keys.current.get(key),
        });
        if (error) throw error;
        setFeedback((f) => ({
          ...f,
          [item]:
            decision === "accept"
              ? "Alias acceptance recorded. Reversible; contacts remain separate."
              : "Rejection recorded.",
        }));
      } else {
        const { error } = await client.rpc("dismiss_path", {
          path_id: row.id,
          reason: null,
        });
        if (error) throw error;
        setFeedback((f) => ({ ...f, [item]: "Path dismissal recorded." }));
      }
      refresh();
    } catch (error) {
      setFeedback((f) => ({
        ...f,
        [item]: `Unable to record: ${error instanceof Error ? error.message : typeof error === "object" && error !== null && "message" in error ? String(error.message) : String(error)}`,
      }));
    } finally {
      setPending(null);
    }
  };
  return (
    <main
      aria-label="Relationship workspace"
      className="min-h-screen bg-[#FAFAF7] p-4 text-[#132A2A] sm:p-8"
    >
      <header className="mb-8 border-b border-[#DDE3DD] pb-5">
        <div className="flex items-center justify-between gap-4">
          <h1 className="text-3xl font-semibold">Sovereign PRM</h1>
          {isMobile && <GlobalSearchButton variant="icon" />}
        </div>
        <div
          aria-label="Relationship lanes"
          className="mt-5 flex flex-wrap gap-3"
        >
          <button
            className={button}
            aria-pressed={!strategic}
            onClick={() => setLane("personal")}
          >
            Personal Relationships
          </button>
          <button
            className={button}
            aria-pressed={strategic}
            onClick={() => setLane("strategic")}
          >
            DXD Strategic Relationships
          </button>
        </div>
        {strategic && (
          <nav aria-label="PRM workspace" className="mt-5 flex flex-wrap gap-5">
            {[
              ["Strategic pipeline", "/deals"],
              ["Intelligence", "/intelligence"],
              ["Dedupe Review", "/dedupe-review"],
            ].map(([title, to]) => (
              <NavLink
                key={to}
                to={to}
                className={({ isActive }) =>
                  `py-2 focus-visible:outline-2 focus-visible:outline-[#346356] ${isActive ? "border-b-2 border-[#346356] font-semibold" : ""}`
                }
              >
                {title}
              </NavLink>
            ))}
          </nav>
        )}
      </header>
      {strategic ? (
        <>
          <h2 className="mb-5 text-2xl font-semibold">
            DXD Strategic Relationships
          </h2>
          <section aria-label="Target contact" className="mb-8">
            <label htmlFor="prm-target" className="mb-2 block font-medium">
              Target contact
            </label>
            <select
              id="prm-target"
              value={target}
              onChange={(e) => setTarget(e.target.value)}
              className="w-full max-w-lg rounded border border-[#DDE3DD] bg-white p-3 focus-visible:outline-2 focus-visible:outline-[#346356]"
            >
              <option value="">Choose a professional contact</option>
              {contacts.data?.map((c) => (
                <option key={c.id} value={c.id}>
                  {name(c.id)}
                </option>
              ))}
            </select>
            <QueryState
              query={contacts}
              empty="No professional contacts available."
            />
            <QueryState
              query={summaries}
              empty="No relationship scores available."
            />
            {summary && (
              <dl className="mt-3 flex flex-wrap gap-6">
                {["depth", "momentum", "leverage"].map(
                  (field) =>
                    summary[field] != null && (
                      <div key={field}>
                        <dt className="capitalize">{field}</dt>
                        <dd className="font-semibold">
                          {label(summary[field])}
                        </dd>
                      </div>
                    ),
                )}
              </dl>
            )}
          </section>
          <div className="grid gap-8 lg:grid-cols-2">
            <section aria-labelledby="warm-title">
              <h2 id="warm-title" className="mb-4 text-xl font-semibold">
                Warm introductions
              </h2>
              {!target ? (
                <p>Select a target to see introduction paths.</p>
              ) : (
                <>
                  <QueryState
                    query={paths}
                    empty="No introduction paths for this target."
                  />
                  <ol className="space-y-4">
                    {paths.data?.map((path) => (
                      <li
                        key={path.id}
                        className="rounded border border-[#DDE3DD] bg-white p-4"
                      >
                        <ol
                          aria-label={`Introduction path ${path.path_rank}`}
                          className="list-inside list-decimal space-y-1"
                        >
                          {(Array.isArray(path.ordered_contact_ids)
                            ? path.ordered_contact_ids
                            : []
                          ).map((id, index) => (
                            <li key={`${id}:${index}`}>{name(id)}</li>
                          ))}
                        </ol>
                        {score(path.path_score) && (
                          <p className="mt-3 text-[#9A7138]">
                            {score(path.path_score)}
                          </p>
                        )}
                        <button
                          className={`${button} mt-3`}
                          disabled={!!pending}
                          onClick={() => void act(path)}
                        >
                          Dismiss path
                        </button>
                        <p role="status">{feedback[`path:${path.id}`]}</p>
                      </li>
                    ))}
                  </ol>
                </>
              )}
            </section>
            <section aria-labelledby="signals-title">
              <h2 id="signals-title" className="mb-4 text-xl font-semibold">
                Pitch signals
              </h2>
              {!target ? (
                <p>Select a target to see pitch signals.</p>
              ) : (
                <>
                  <QueryState
                    query={signals}
                    empty="No pitch signals for this target."
                  />
                  <ol className="space-y-4">
                    {signals.data?.map((signal) => (
                      <li
                        key={signal.id}
                        className="rounded border border-[#DDE3DD] bg-white p-4"
                      >
                        <h3 className="font-medium">
                          {label(signal.category).replaceAll("_", " ")}
                        </h3>
                        <span className="my-2 inline-block rounded bg-[#DDE3DD] px-2 py-1 text-sm">
                          {label(signal.source_badge).replaceAll("_", " ")}
                        </span>
                        {score(signal.hybrid_rrf_score) && (
                          <p>{score(signal.hybrid_rrf_score)}</p>
                        )}
                        {signal.source_badge === "public_source" && (
                          <p className="my-2 max-w-prose">
                            {label(signal.public_excerpt).slice(0, 280)}
                          </p>
                        )}
                        {signal.source_badge !== "private_pointer" &&
                          https(signal.source_uri) && (
                            <a
                              href={https(signal.source_uri)}
                              target="_blank"
                              rel="noopener noreferrer"
                              className="text-[#346356] underline focus-visible:outline-2"
                            >
                              Source for{" "}
                              {label(signal.category).replaceAll("_", " ")}
                            </a>
                          )}
                      </li>
                    ))}
                  </ol>
                </>
              )}
            </section>
          </div>
          <section
            aria-labelledby="dedupe-title"
            className="mt-10 border-t border-[#DDE3DD] pt-6"
          >
            <h2 id="dedupe-title" className="text-xl font-semibold">
              {location.pathname === "/dedupe-review"
                ? "Dedupe Review"
                : "Reversible dedupe review"}
            </h2>
            <p className="my-3">
              Review potential aliases. Accepting records a reversible decision
              and keeps both contacts.
            </p>
            <QueryState
              query={candidates}
              empty="No duplicate candidates to review."
            />
            <ul className="divide-y divide-[#DDE3DD]">
              {candidates.data?.map((candidate) => (
                <li key={candidate.id} className="py-5">
                  <h3 className="font-medium">
                    {name(candidate.left_contact_id)} /{" "}
                    {name(candidate.right_contact_id)}
                  </h3>
                  {score(candidate.score) && <p>{score(candidate.score)}</p>}
                  <div className="mt-3 flex flex-wrap gap-3">
                    <button
                      className={button}
                      disabled={!!pending}
                      onClick={() => void act(candidate, "accept")}
                    >
                      Accept alias
                    </button>
                    <button
                      className={button}
                      disabled={!!pending}
                      onClick={() => void act(candidate, "reject")}
                    >
                      Reject alias
                    </button>
                  </div>
                  <p role="status" className="mt-2">
                    {feedback[`candidate:${candidate.id}`]}
                  </p>
                </li>
              ))}
            </ul>
          </section>
        </>
      ) : (
        <PresencePanel />
      )}
    </main>
  );
};
