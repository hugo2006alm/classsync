import { readFileSync, readdirSync } from "node:fs";
import { request } from "node:http";
import type { IncomingMessage } from "node:http";
import { Miniflare, convertV4MiniflareOptions } from "miniflare";
import { expect, it } from "vitest";

const admin = "synthetic-transport-admin-0000000000000000";

function incompleteChunkedRequest(url: URL, path: string, headers: Record<string, string>) {
  return new Promise<{ status: number | undefined; body: string; ended: boolean }>((resolve, reject) => {
    const req = request(new URL(path, url), {
      method: "POST",
      headers: { ...headers, "transfer-encoding": "chunked", connection: "close" },
    }, (response: IncomingMessage) => {
      const body: Buffer[] = [];
      response.on("data", (chunk: Buffer) => body.push(chunk));
      response.on("error", (error) => { clearTimeout(timeout); req.destroy(); reject(error); });
      response.on("end", () => {
        clearTimeout(timeout);
        resolve({
          status: response.statusCode,
          body: Buffer.concat(body).toString("utf8"),
          ended: req.writableEnded,
        });
        req.destroy();
      });
    });
    const timeout = setTimeout(() => {
      req.destroy();
      reject(new Error("No 413 before unfinished chunked request timeout"));
    }, 5000);
    req.on("error", (error) => { clearTimeout(timeout); reject(error); });
    req.write("x".repeat(2048));
    req.write("x".repeat(2049));
    // Deliberately never send the terminating chunk. A rejection that waits
    // for the client to upload the rest of the body cannot pass this test.
    // The local HTTP socket (not Miniflare's Undici dispatchFetch wrapper)
    // observes the complete early response before the request is destroyed.
  });
}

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
