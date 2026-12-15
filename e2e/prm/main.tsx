import { createRoot } from "react-dom/client";
import { CoreAdminContext } from "ra-core";
import { MemoryRouter } from "react-router";
import { PrmWorkspace } from "../../src/components/atomic-crm/prm/PrmWorkspace";
import { provider } from "./fixture";
import "../../src/index.css";
createRoot(document.getElementById("root")!).render(
  <MemoryRouter
    initialEntries={[
      new URLSearchParams(location.search).get("route") ?? "/intelligence",
    ]}
  >
    <CoreAdminContext dataProvider={provider}>
      <PrmWorkspace />
    </CoreAdminContext>
  </MemoryRouter>,
);
