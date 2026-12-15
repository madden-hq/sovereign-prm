import { afterEach, expect, it, vi } from "vitest";
import { render } from "vitest-browser-react";
import { page } from "vitest/browser";
import { MemoryRouter } from "react-router";
import { StrictMode } from "react";
vi.hoisted(() => {
  window._atomicCrmConfig = {
    supabaseUrl: "https://prm.invalid",
    supabasePublishableKey: "synthetic-public-key",
  };
});
import App from "./App";

afterEach(async () => {
  vi.unstubAllGlobals();
  await page.viewport(1280, 800);
});

it.each([
  { mode: "plain desktop", strict: false, width: 1280 },
  { mode: "strict desktop", strict: true, width: 1280 },
  { mode: "plain mobile", strict: false, width: 375 },
  { mode: "strict mobile", strict: true, width: 375 },
])(
  "renders the real signed-out login at /: $mode",
  async ({ strict, width }) => {
    localStorage.clear();
    await page.viewport(width, 800);
    const unexpectedRequests: string[] = [];
    vi.stubGlobal(
      "fetch",
      vi.fn(async (input: RequestInfo | URL) => {
        const origin = new URL(
          input instanceof Request ? input.url : String(input),
        ).origin;
        if (origin !== "https://prm.invalid") {
          unexpectedRequests.push(origin);
          throw new Error("Unexpected network destination");
        }
        return new Response(
          JSON.stringify({ code: "42501", message: "Synthetic unauthorized" }),
          {
            status: 403,
            headers: { "Content-Type": "application/json" },
          },
        );
      }),
    );
    const app = (
      <MemoryRouter initialEntries={["/"]}>
        <App />
      </MemoryRouter>
    );
    await render(strict ? <StrictMode>{app}</StrictMode> : app);
    await expect
      .element(page.getByRole("button", { name: "Sign in", exact: true }))
      .toBeVisible();
    await page.getByLabelText(/Email/).fill("synthetic@prm.example");
    await page.getByLabelText(/Password/).fill("synthetic-password");
    await expect
      .element(page.getByRole("textbox", { name: "Email" }))
      .toHaveValue("synthetic@prm.example");
    await expect
      .element(
        page.getByRole("heading", { name: "Sovereign PRM", exact: true }),
      )
      .not.toBeInTheDocument();
    expect(unexpectedRequests).toEqual([]);
  },
);
