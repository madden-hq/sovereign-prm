import { useState } from "react";
import { useDataProvider, useGetList, useRefresh } from "ra-core";
import { QueryState } from "./shared";
import { ready, sameId, text, type Row } from "./model";

/** Authored context is deliberately separate from the empty touch timeline. */
export function PresencePanel({
  contact,
  personal,
}: {
  contact: Row;
  personal: boolean;
}) {
  const provider = useDataProvider();
  const refresh = useRefresh();
  const notes = useGetList<Row>("contact_notes", {
    pagination: { page: 1, perPage: 50 },
    sort: { field: "date", order: "DESC" },
    filter: { contact_id: contact.id },
  });
  const dates = useGetList<Row>("tasks", {
    pagination: { page: 1, perPage: 50 },
    sort: { field: "due_date", order: "ASC" },
    filter: { contact_id: contact.id },
  });
  const [message, setMessage] = useState("");
  const [pending, setPending] = useState(false);
  async function addDate(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (pending) return;
    const form = event.currentTarget;
    const values = new FormData(form);
    const date = String(values.get("date"));
    const reminder = String(values.get("text") ?? "").trim();
    if (!/^\d{4}-\d{2}-\d{2}$/.test(date) || !reminder) return;
    setPending(true);
    setMessage("");
    try {
      await provider.create("tasks", {
        data: {
          contact_id: contact.id,
          type: String(values.get("kind")),
          text: reminder,
          due_date: new Date(date + "T12:00:00Z").toISOString(),
        },
      });
      setMessage("Key date saved.");
      form.reset();
      refresh();
    } catch {
      setMessage("Unable to save key date. Try again.");
    } finally {
      setPending(false);
    }
  }
  return (
    <>
      <h3>Context</h3>
      <p className="whitespace-pre-wrap">
        {text(contact.background) || "No authored context recorded."}
      </p>
      <h3>Last touch</h3>
      <section aria-label="Last-touch timeline">
        <p className="prm-muted">No touch history available.</p>
      </section>
      {typeof contact.cadence_days === "number" && (
        <p className="prm-muted">
          Preferred cadence: every {contact.cadence_days} days.
        </p>
      )}
      <h3>Your notes</h3>
      <QueryState query={notes} empty="No authored notes recorded." />
      {ready(notes) && (
        <ul>
          {notes.data
            ?.filter((n) => sameId(n.contact_id, contact.id))
            .map((n) => (
              <li key={n.id} className="whitespace-pre-wrap">
                {text(n.text)}
              </li>
            ))}
        </ul>
      )}
      <h3>{personal ? "Birthdays & key dates" : "Open commitments"}</h3>
      <QueryState query={dates} empty="No dates or commitments recorded." />
      {ready(dates) && (
        <ul>
          {dates.data
            ?.filter((t) => sameId(t.contact_id, contact.id) && !t.done_date)
            .map((t) => (
              <li key={t.id}>
                {text(t.text)}{" "}
                {text(t.due_date) && (
                  <time dateTime={text(t.due_date)}>
                    {text(t.due_date).slice(0, 10)}
                  </time>
                )}
              </li>
            ))}
        </ul>
      )}
      {personal && (
        <form onSubmit={(e) => void addDate(e)}>
          <h3>Add a key date</h3>
          <label>
            Kind
            <select name="kind">
              <option value="birthday">Birthday</option>
              <option value="key_date">Key date</option>
            </select>
          </label>
          <label>
            Date
            <input name="date" type="date" required />
          </label>
          <label>
            Reminder
            <input name="text" required maxLength={500} />
          </label>
          <button disabled={pending}>Save key date</button>
          <p role="status">{message}</p>
        </form>
      )}
    </>
  );
}
