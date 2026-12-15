import { readFileSync } from "node:fs";
import ts from "typescript";
import { describe, expect, it } from "vitest";

const read = (path: string) =>
  readFileSync(
    new URL(`../src/components/atomic-crm/${path}`, import.meta.url),
    "utf8",
  );
const crm = read("root/CRM.tsx");
const ast = ts.createSourceFile(
  "CRM.tsx",
  crm,
  ts.ScriptTarget.Latest,
  true,
  ts.ScriptKind.TSX,
);
const elements: ts.JsxSelfClosingElement[] = [];
const visit = (node: ts.Node) => {
  if (ts.isJsxSelfClosingElement(node)) elements.push(node);
  ts.forEachChild(node, visit);
};
visit(ast);
const resources = elements.filter(
  (node) => node.tagName.getText(ast) === "Resource",
);
const named = (name: string) =>
  resources.filter((node) =>
    node.attributes.properties.some(
      (attr) =>
        ts.isJsxAttribute(attr) &&
        attr.name.getText(ast) === "name" &&
        attr.initializer &&
        ts.isStringLiteral(attr.initializer) &&
        attr.initializer.text === name,
    ),
  );

describe("PRM production route boundary", () => {
  it("never imports or mounts privileged pages in either responsive admin", () => {
    for (const page of [
      "SignupPage",
      "ConfirmationRequired",
      "ForgotPasswordPage",
      "SetPasswordPage",
      "OAuthConsentPage",
      "SettingsPage",
      "SettingsPageMobile",
      "ProfilePage",
      "ImportPage",
    ]) {
      expect(crm).not.toContain(page);
    }
    const routes = elements.filter(
      (node) => node.tagName.getText(ast) === "Route",
    );
    expect(routes.map((node) => node.getText(ast))).toEqual([
      '<Route path="/intelligence" element={<PrmWorkspace />} />',
      '<Route path="/dedupe-review" element={<PrmWorkspace />} />',
      "<Route path={ChangelogPage.path} element={<ChangelogPage />} />",
      '<Route path="/intelligence" element={<PrmWorkspace />} />',
      '<Route path="/dedupe-review" element={<PrmWorkspace />} />',
      "<Route path={ChangelogPage.path} element={<ChangelogPage />} />",
      '<Route path=":id/notes/:noteId" element={<NoteShowPage />} />',
    ]);
  });

  it("retains CRM resources and desktop CRUD registrations", () => {
    for (const name of ["contacts", "companies", "deals"]) {
      expect(
        named(name).some((node) =>
          node.attributes.properties.some(
            (attr) =>
              ts.isJsxSpreadAttribute(attr) &&
              attr.expression.getText(ast) === name,
          ),
        ),
      ).toBe(true);
    }
    for (const name of ["contact_notes", "deal_notes", "tasks", "tags"])
      expect(named(name).length).toBeGreaterThan(0);
    expect(crm).toContain("list={ContactListMobile}");
    expect(crm).toContain("show={ContactShow}");
    expect(crm).toContain("show={CompanyShow}");
    expect(crm).toContain("list={MobileTasksList}");
    expect(named("sales")).toHaveLength(2);
    for (const node of named("sales"))
      expect(node.attributes.properties).toHaveLength(1);
    expect(crm).toContain("dataProvider = defaultDataProviderBuilder()");
    expect(crm).toContain("authProvider = defaultAuthProviderBuilder()");
  });

  it("always starts at login without bootstrap or signup", () => {
    const start = read("login/StartPage.tsx");
    expect(start).toContain("<LoginPage />");
    expect(start).not.toMatch(
      /useQuery|isInitialized|Navigate|sign-up|useDataProvider/,
    );
  });

  it("uses the exact fundraising stages and terminal pipeline status", () => {
    const config = read("root/defaultConfiguration.ts");
    const stages = config.match(
      /export const defaultDealStages = \[([\s\S]*?)\];/,
    )![1];
    expect(
      [...stages.matchAll(/value: "([^"]+)"/g)].map((match) => match[1]),
    ).toEqual([
      "Target",
      "Warm_Intro_Requested",
      "First_Meeting",
      "Partner_Pitch_Data_Room",
      "Soft_Circle",
      "Term_Sheet_Docs",
      "Wired",
    ]);
    expect([...stages.matchAll(/label: "([^"]+)"/g)]).toHaveLength(7);
    expect(config).toContain('defaultDealPipelineStatuses = ["Wired"]');
    expect(config).toContain('defaultTitle = "Sovereign PRM"');
  });
});
