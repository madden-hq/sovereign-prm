import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";

const source = (path: string) =>
  readFileSync(new URL(path, import.meta.url), "utf8");

const routes = [
  "users",
  "update_password",
  "postmark",
  "delete_note_attachments",
  "merge_contacts",
  "mcp",
];

describe("disabled inherited endpoints", () => {
  it.each(routes)(
    "%s has no inherited capabilities and denies every method",
    async (route) => {
      const code = source(`../${route}/index.ts`);
      expect(code).not.toMatch(
        /\b(?:import|require|fetch|AuthMiddleware|UserMiddleware|supabaseAdmin|createClient)\b/,
      );
      expect(code).not.toMatch(
        /Deno\.env|\.auth\b|\.storage\b|\.rpc\b|\.from\s*\(|\b(?:SELECT|INSERT|UPDATE|DELETE)\b/i,
      );
      expect(code).toMatch(/^Deno\.serve\(\s*\(\) =>/);
      expect(code).toMatch(/status: 403/);
      let handler: () => Response = () => {
        throw new Error("No handler registered");
      };
      // Evaluate only the self-contained stub, with no Deno environment or clients.
      new Function("Deno", code)({
        serve: (callback: () => Response) => {
          handler = callback;
        },
      });
      for (const method of [
        "GET",
        "HEAD",
        "POST",
        "PUT",
        "PATCH",
        "DELETE",
        "OPTIONS",
        "TRACE",
        "CONNECT",
      ]) {
        const response = (handler as (request: { method: string }) => Response)(
          { method },
        );
        expect(response.status).toBe(403);
        expect(response.headers.get("Content-Type")).toBe("application/json");
        expect(response.headers.get("Access-Control-Allow-Origin")).toBe("*");
        expect(response.headers.has("Access-Control-Allow-Credentials")).toBe(
          false,
        );
        await expect(response.json()).resolves.toEqual({
          error: "This endpoint is disabled",
        });
      }
    },
  );
});

describe("retained clients are scoped to prm", () => {
  it.each(["./supabaseAdmin.ts", "./authentication.ts"])(
    "%s explicitly pins schema and profiles",
    (path) => {
      const code = source(path);
      expect(code.match(/\bcreateClient\s*\(/g)).toHaveLength(1);
      const config = code.slice(code.indexOf("createClient("));
      expect(config).toMatch(/db:\s*\{\s*schema:\s*"prm"\s*\}/);
      expect(config).toMatch(/"Accept-Profile":\s*"prm"/);
      expect(config).toMatch(/"Content-Profile":\s*"prm"/);
      if (path.includes("authentication")) {
        expect(config).toMatch(/Authorization:\s*authHeader/);
      }
    },
  );
});
