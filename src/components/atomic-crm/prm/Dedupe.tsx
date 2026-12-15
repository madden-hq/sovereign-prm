import { useRef, useState } from "react";
import { useGetList, useRefresh } from "ra-core";
import { getSupabaseClient } from "../providers/supabase/supabase";
import { QueryState } from "./shared";
import { complete, nameFor, ready, sameId, text, type Row } from "./model";
export function Dedupe({ people, search }: { people: Row[]; search: string }) {
  const refresh = useRefresh();
  const candidates = useGetList<Row>("dedupe_candidates", {
    pagination: { page: 1, perPage: 25 },
    sort: { field: "computed_at", order: "DESC" },
  });
  const decisions = useGetList<Row>(
    "dedupe_decisions",
    {
      pagination: { page: 1, perPage: 1000 },
      filter: {
        "candidate_id@in": `(${candidates.data?.map((c) => c.id).join(",") || "00000000-0000-0000-0000-000000000000"})`,
      },
    },
    { enabled: ready(candidates) },
  );
  const keys = useRef(new Map<string, string>());
  const [hidden, setHidden] = useState(new Set<string>());
  const [pending, setPending] = useState(false);
  const [message, setMessage] = useState("");
  const candidateKey = (c: Row) => `${c.id}:${c.candidate_version}`;
  const available =
    ready(candidates) && complete(decisions)
      ? (candidates.data?.filter(
          (c) =>
            !hidden.has(candidateKey(c)) &&
            !decisions.data?.some(
              (d) =>
                sameId(d.candidate_id, c.id) &&
                d.candidate_version === c.candidate_version,
            ) &&
            `${nameFor(people, c.left_contact_id)} ${nameFor(people, c.right_contact_id)}`
              .toLowerCase()
              .includes(search.toLowerCase()),
        ) ?? [])
      : [];
  async function decide(row: Row, decision: "accept" | "reject") {
    if (pending) return;
    setPending(true);
    setMessage("");
    const key = `${candidateKey(row)}:${decision}`;
    if (!keys.current.has(key)) keys.current.set(key, crypto.randomUUID());
    try {
      const { error } = await getSupabaseClient().rpc(
        "record_dedupe_decision",
        {
          candidate_id: row.id,
          candidate_version: row.candidate_version,
          decision,
          note: null,
          idempotency_key: keys.current.get(key),
        },
      );
      if (error) throw error;
      setHidden((old) => new Set([...old, candidateKey(row)]));
      setMessage(
        decision === "accept"
          ? "Reversible link recorded. Both contacts remain separate."
          : "Kept separate.",
      );
      refresh();
    } catch {
      setMessage("Unable to record decision. Try again.");
    } finally {
      setPending(false);
    }
  }
  return (
    <article aria-label="Duplicate review">
      <h2>Dedupe</h2>
      <p>
        Review possible matches. Linking records a reversible decision and keeps
        both contacts.
      </p>
      <QueryState
        query={candidates}
        empty="No duplicate candidates to review."
      />
      <QueryState query={decisions} empty="" requireComplete />
      {ready(candidates) &&
        complete(decisions) &&
        !!candidates.data?.length &&
        !available.length && <p>No duplicate candidates to review.</p>}
      {available.map((c) => {
        const left = people.find((p) => sameId(p.id, c.left_contact_id));
        const right = people.find((p) => sameId(p.id, c.right_contact_id));
        return (
          <section key={candidateKey(c)} className="prm-review">
            <h3>
              {nameFor(people, c.left_contact_id)} /{" "}
              {nameFor(people, c.right_contact_id)}
            </h3>
            <table aria-label="Contact comparison">
              <thead>
                <tr>
                  <th scope="col">Field</th>
                  <th scope="col">First contact</th>
                  <th scope="col">Second contact</th>
                </tr>
              </thead>
              <tbody>
                {[
                  [
                    "Name",
                    nameFor(people, c.left_contact_id),
                    nameFor(people, c.right_contact_id),
                  ],
                  [
                    "Role",
                    text(left?.title) || "Not recorded",
                    text(right?.title) || "Not recorded",
                  ],
                ].map(([field, a, b]) => (
                  <tr key={field}>
                    <th scope="row">{field}</th>
                    <td>{a}</td>
                    <td>{b}</td>
                  </tr>
                ))}
              </tbody>
            </table>
            <div className="prm-actions">
              <button
                disabled={pending}
                onClick={() => void decide(c, "accept")}
              >
                Link as same person
              </button>
              <button
                disabled={pending}
                onClick={() => void decide(c, "reject")}
              >
                Keep separate
              </button>
            </div>
          </section>
        );
      })}
      <p role="status">{message}</p>
    </article>
  );
}
