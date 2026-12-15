import { useState } from "react";
import {
  useDataProvider,
  useGetList,
  useRefresh,
  type RaRecord,
} from "ra-core";
import { Link } from "react-router";
type Row = RaRecord & Record<string, unknown>;
export function PresencePanel() {
  const provider = useDataProvider();
  const refresh = useRefresh();
  const contacts = useGetList<Row>("personal_contacts", {
    pagination: { page: 1, perPage: 1000 },
    sort: { field: "last_name", order: "ASC" },
  });
  const notes = useGetList<Row>("contact_notes", {
    pagination: { page: 1, perPage: 1000 },
    sort: { field: "date", order: "DESC" },
  });
  const dates = useGetList<Row>("tasks", {
    pagination: { page: 1, perPage: 1000 },
    sort: { field: "due_date", order: "ASC" },
  });
  const [message, setMessage] = useState("");
  const [pending, setPending] = useState(false);
  const personal =
    contacts.data?.filter(
      (c) => c.classification === "family" || c.classification === "friend",
    ) ?? [];
  async function addDate(
    event: React.FormEvent<HTMLFormElement>,
    contact: Row,
  ) {
    event.preventDefault();
    const form = event.currentTarget;
    const values = new FormData(form);
    setPending(true);
    setMessage("");
    try {
      const date = String(values.get("date"));
      if (!/^\d{4}-\d{2}-\d{2}$/.test(date))
        throw new Error("Choose a valid date");
      await provider.create("tasks", {
        data: {
          contact_id: contact.id,
          type: String(values.get("kind")),
          text: String(values.get("text")).trim(),
          due_date: new Date(date + "T12:00:00Z").toISOString(),
        },
      });
      setMessage("Key date saved.");
      form.reset();
      refresh();
    } catch (error) {
      setMessage(
        error instanceof Error ? error.message : "Unable to save key date.",
      );
    } finally {
      setPending(false);
    }
  }
  return (
    <section aria-labelledby="presence-title">
      <h2 id="presence-title" className="text-2xl font-semibold">
        Personal Relationships
      </h2>
      <p className="my-3 max-w-prose">
        Stay present for the people who matter. Keep birthdays, key dates,
        personal notes and how you met together.
      </p>
      <Link to="/contacts" className="text-[#346356] underline">
        Manage personal contacts
      </Link>
      {contacts.isPending && (
        <p role="status">Loading personal relationships…</p>
      )}
      {(contacts.error || notes.error || dates.error) && (
        <p role="alert">Unable to load personal relationship details.</p>
      )}
      {!contacts.isPending && !contacts.error && !personal.length && (
        <p className="my-6">No personal relationships added yet.</p>
      )}
      <p role="status">{message}</p>
      <div className="mt-6 grid gap-6 md:grid-cols-2">
        {personal.map((c) => (
          <article
            key={c.id}
            className="rounded border border-[#DDE3DD] bg-white p-5"
          >
            <h3 className="text-xl font-medium">
              <Link to={`/contacts/${c.id}/show`}>
                {String(c.first_name ?? "")} {String(c.last_name ?? "")}
              </Link>
            </h3>
            <p className="my-2 capitalize">
              {String(c.classification)} · {String(c.cadence_days ?? 90)} day
              touchpoint cadence
            </p>
            <h4 className="mt-4 font-medium">
              How we met &amp; personal context
            </h4>
            <p className="whitespace-pre-wrap">
              {String(c.background || "No personal context recorded.")}
            </p>
            <h4 className="mt-4 font-medium">Personal notes</h4>
            <ul>
              {notes.data
                ?.filter((n) => n.contact_id === c.id)
                .slice(0, 5)
                .map((n) => (
                  <li key={n.id} className="mt-2 whitespace-pre-wrap">
                    {String(n.text)}
                  </li>
                ))}
            </ul>
            <h4 className="mt-4 font-medium">Birthdays &amp; key dates</h4>
            <ul>
              {dates.data
                ?.filter((t) => t.contact_id === c.id && !t.done_date)
                .map((t) => (
                  <li key={t.id} className="mt-2">
                    {String(t.text)} ·{" "}
                    <time dateTime={String(t.due_date)}>
                      {String(t.due_date).slice(0, 10)}
                    </time>
                  </li>
                ))}
            </ul>
            <form
              className="mt-4 space-y-3"
              onSubmit={(e) => void addDate(e, c)}
            >
              <label className="block">
                Kind
                <select name="kind" className="block w-full rounded border p-2">
                  <option value="birthday">Birthday</option>
                  <option value="key_date">Key date</option>
                </select>
              </label>
              <label className="block">
                Date
                <input
                  name="date"
                  type="date"
                  required
                  className="block w-full rounded border p-2"
                />
              </label>
              <label className="block">
                Reminder
                <input
                  name="text"
                  required
                  maxLength={500}
                  className="block w-full rounded border p-2"
                />
              </label>
              <button
                disabled={pending}
                className="rounded border border-[#346356] px-3 py-2 text-[#346356] focus-visible:outline-2"
              >
                Save key date
              </button>
            </form>
          </article>
        ))}
      </div>
    </section>
  );
}
