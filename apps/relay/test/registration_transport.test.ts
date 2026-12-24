import { readFileSync, readdirSync } from "node:fs";
import { Miniflare, convertV4MiniflareOptions } from "miniflare";
import { expect, it } from "vitest";
import { incompleteChunkedRequest } from "./support/incomplete_chunked_request";

const admin = "synthetic-transport-admin-0000000000000000";


it("returns a complete HTTP 413 before chunked EOF without mutating isolated D1", async () => {
  const runtime = new Miniflare(convertV4MiniflareOptions({ workers: [{
    name: "registration-local-transport", modules: true, scriptPath: "dist/entrypoint.js",
    compatibilityDate: "2026-09-01", d1Databases: ["DB"],
    bindings: {
      ACCOUNT_REGISTRATION_MODE: "open", RELAY_ADMIN_TOKEN: admin,
      DEVICE_API_TOKEN: "synthetic-legacy-only", FIREFLIES_WEBHOOK_SECRET: "synthetic-local-only",
    },
  }] }));
  try {
    const db = await runtime.getD1Database("DB");
    for (const file of readdirSync("migrations").filter((name) => name.endsWith(".sql")).sort()) {
      for (const sql of readFileSync(`migrations/${file}`, "utf8").split(";").filter((sql) => sql.trim())) {
        await db.prepare(sql).run();
      }
    }
    const rows = async () => [
      (await db.prepare("SELECT COUNT(*) AS n FROM sync_accounts").first<{ n: number }>())!.n,
      (await db.prepare("SELECT COUNT(*) AS n FROM registration_invites").first<{ n: number }>())!.n,
    ];
    expect(await rows()).toEqual([0, 0]);
    const url = await runtime.ready;
    // Two separate connections per route exercise real HTTP early response.
    for (let attempt = 0; attempt < 2; attempt++) {
      for (const path of ["/accounts", "/admin/invites"]) {
        const headers: Record<string, string> = path.startsWith("/admin") ? { authorization: `Bearer ${admin}` } : {};
        const response = await incompleteChunkedRequest(url, path, headers);
        expect(response.ended).toBe(false);
        expect(response.complete).toBe(true);
        expect(response.status).toBe(413);
        expect(JSON.parse(response.body)).toEqual({ error: "payload_too_large" });
      }
    }
    expect(await rows()).toEqual([0, 0]);
    // Rejection does not poison the runtime or leave an account half-created.
    const accepted = await runtime.dispatchFetch("https://relay.test/accounts", { method: "POST" });
    expect(accepted.status).toBe(201);
    expect(await accepted.json()).toMatchObject({ protocolVersion: 3 });
    expect(await rows()).toEqual([1, 0]);
  } finally { await runtime.dispose(); }
}, 30000);
