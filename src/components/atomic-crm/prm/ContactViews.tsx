import { useRef, useState } from "react";
import { useGetList } from "ra-core";
import { PresencePanel } from "./PresencePanel";
import { PathView } from "./PathView";
import { QueryState } from "./shared";
import {
  personName,
  publicSource,
  ready,
  sameId,
  text,
  type Row,
} from "./model";

export function ContactViews({
  contact,
  people,
  personal,
}: {
  contact: Row;
  people: Row[];
  personal: boolean;
}) {
  const tabs = ["Brief", "Intro Paths", "Public Intel"];
  const [view, setView] = useState("Brief");
  const refs = useRef<(HTMLButtonElement | null)[]>([]);
  return (
    <article aria-label="Selected contact">
      <h2>{personName(contact)}</h2>
      <p className="prm-muted">
        {personal ? text(contact.classification) : text(contact.title)}
      </p>
      <div className="prm-switcher" role="tablist" aria-label="Contact views">
        {tabs.map((tab, i) => (
          <button
            key={tab}
            ref={(el) => {
              refs.current[i] = el;
            }}
            role="tab"
            id={`prm-tab-${i}`}
            aria-controls="prm-contact-panel"
            aria-selected={view === tab}
            tabIndex={view === tab ? 0 : -1}
            onClick={() => setView(tab)}
            onKeyDown={(event) => {
              const next =
                event.key === "ArrowRight"
                  ? (i + 1) % tabs.length
                  : event.key === "ArrowLeft"
                    ? (i + tabs.length - 1) % tabs.length
                    : event.key === "Home"
                      ? 0
                      : event.key === "End"
                        ? tabs.length - 1
                        : -1;
              if (next < 0) return;
              event.preventDefault();
              setView(tabs[next]);
              refs.current[next]?.focus();
            }}
          >
            {tab}
          </button>
        ))}
      </div>
      <section
        id="prm-contact-panel"
        role="tabpanel"
        tabIndex={0}
        aria-labelledby={`prm-tab-${tabs.indexOf(view)}`}
      >
        {view === "Brief" && (
          <PresencePanel contact={contact} personal={personal} />
        )}
        {view === "Intro Paths" &&
          (personal ? (
            <p>Introduction paths are not available for Personal contacts.</p>
          ) : (
            <PathView target={contact.id} people={people} />
          ))}
        {view === "Public Intel" &&
          (personal ? (
            <p>Public intelligence is not collected for Personal contacts.</p>
          ) : (
            <PublicIntel target={contact.id} />
          ))}
      </section>
    </article>
  );
}
function PublicIntel({ target }: { target: Row["id"] }) {
  const signals = useGetList<Row>("computed_pitch_resonance", {
    pagination: { page: 1, perPage: 25 },
    sort: { field: "resonance_rank", order: "ASC" },
    filter: { target_contact_id: target },
  });
  const sources = ready(signals)
    ? (signals.data
        ?.filter((s) => sameId(s.target_contact_id, target))
        .flatMap((s) => {
          const source = publicSource(s);
          return source ? [{ ...source, id: s.id }] : [];
        }) ?? [])
    : [];
  return (
    <>
      <h3>Public Intel</h3>
      <QueryState
        query={signals}
        empty="No public sources available for this person."
      />
      {ready(signals) && !!signals.data?.length && !sources.length && (
        <p>No public sources available for this person.</p>
      )}
      {sources.map((s) => (
        <div key={s.id}>
          <p>{s.excerpt}</p>
          <a href={s.href} target="_blank" rel="noopener noreferrer">
            Read public source
          </a>
        </div>
      ))}
    </>
  );
}
