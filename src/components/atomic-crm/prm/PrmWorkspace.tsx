import { useState } from "react";
import { useIsMobile } from "@/hooks/use-mobile";
import { GlobalSearchButton } from "../search/GlobalSearchButton";
import { useGetList } from "ra-core";
import { useLocation, useNavigate } from "react-router";
import { ContactViews } from "./ContactViews";
import { Dedupe } from "./Dedupe";
import { Hubs } from "./Hubs";
import { QueryState } from "./shared";
import { personName, ready, sameId, text, type Row } from "./model";
import "./prm.css";

type Section = "Personal" | "Strategic" | "Hubs" | "Dedupe";
const sections: Section[] = ["Personal", "Strategic", "Hubs", "Dedupe"];
export function PrmWorkspace() {
  const location = useLocation();
  // A changed route is a fresh workspace; no contact/path survives navigation.
  return (
    <Workspace
      key={location.pathname}
      initial={
        sections.includes(location.state?.prmSection)
          ? location.state.prmSection
          : location.pathname === "/dedupe-review"
            ? "Dedupe"
            : "Strategic"
      }
    />
  );
}
function Workspace({ initial }: { initial: Section }) {
  const isMobile = useIsMobile();
  const navigate = useNavigate();
  const location = useLocation();
  const [section, setSection] = useState<Section>(initial);
  const [search, setSearch] = useState("");
  const [selected, setSelected] = useState("");
  function changeSection(next: Section) {
    setSelected("");
    setSearch("");
    const path = next === "Dedupe" ? "/dedupe-review" : "/intelligence";
    if (path !== location.pathname)
      navigate(path, { state: { prmSection: next } });
    setSection(next);
  }
  return (
    <main className="prm" aria-label="Relationship workspace">
      <header>
        <h1>Sovereign PRM</h1>
        {isMobile && <GlobalSearchButton variant="icon" />}
        <nav aria-label="Sections">
          {sections.map((s) => (
            <button
              key={s}
              aria-current={section === s ? "page" : undefined}
              onClick={() => changeSection(s)}
            >
              {s}
            </button>
          ))}
        </nav>
        <label className="prm-search">
          <span className="sr-only">Search people</span>
          <input
            type="search"
            placeholder="Search people…"
            value={search}
            onChange={(e) => {
              setSearch(e.target.value);
              setSelected("");
            }}
          />
        </label>
      </header>
      <People
        key={section}
        section={section}
        search={search}
        selected={selected}
        select={setSelected}
        open={(id) => {
          setSection("Strategic");
          setSearch("");
          setSelected(id);
        }}
      />
    </main>
  );
}
function People({
  section,
  search,
  selected,
  select,
  open,
}: {
  section: Section;
  search: string;
  selected: string;
  select: (id: string) => void;
  open: (id: string) => void;
}) {
  const personal = section === "Personal";
  // Personal never mounts any component containing an Engine query.
  const contacts = useGetList<Row>(
    personal ? "personal_contacts" : "contacts",
    {
      pagination: { page: 1, perPage: 1000 },
      sort: { field: "last_name", order: "ASC" },
      filter: personal ? {} : { classification: "professional" },
    },
  );
  const people = ready(contacts)
    ? (contacts.data?.filter((c) =>
        personal
          ? c.classification === "friend" || c.classification === "family"
          : c.classification === "professional",
      ) ?? [])
    : [];
  const visible = people.filter((c) =>
    `${personName(c)} ${text(c.title)}`
      .toLowerCase()
      .includes(search.toLowerCase()),
  );
  const contact = visible.find((c) => sameId(c.id, selected));
  if (section === "Hubs" || section === "Dedupe")
    return (
      <>
        <QueryState
          query={contacts}
          empty="No professional contacts available."
        />
        {ready(contacts) &&
          (section === "Hubs" ? (
            <Hubs key={search} people={people} search={search} open={open} />
          ) : (
            <Dedupe people={people} search={search} />
          ))}
      </>
    );
  return (
    <div className="prm-split">
      <aside aria-label={`${section} contacts`}>
        <h2>{section}</h2>
        <QueryState
          query={contacts}
          empty={
            personal
              ? "No personal contacts available."
              : "No professional contacts available."
          }
        />
        {ready(contacts) && !!people.length && !visible.length && (
          <p>No people match this search.</p>
        )}
        <ul className="prm-people">
          {visible.map((c) => (
            <li key={c.id}>
              <button
                aria-current={sameId(c.id, selected) ? "true" : undefined}
                onClick={() => select(String(c.id))}
              >
                {personName(c)}
                <small>
                  {personal ? text(c.classification) : text(c.title)}
                </small>
              </button>
            </li>
          ))}
        </ul>
        {(contacts.total ?? 0) > people.length && ready(contacts) && (
          <p className="prm-muted">
            Showing the loaded contacts. Coverage may be incomplete.
          </p>
        )}
      </aside>
      {contact ? (
        <ContactViews
          key={`${section}:${selected}:${search}`}
          contact={contact}
          people={people}
          personal={personal}
        />
      ) : (
        <article>
          <h2>Your relationships</h2>
          <p className="prm-muted">Choose a person to open their Brief.</p>
        </article>
      )}
    </div>
  );
}
