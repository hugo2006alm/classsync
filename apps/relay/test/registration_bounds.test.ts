import { readFileSync, readdirSync } from "node:fs";
import { Miniflare, convertV4MiniflareOptions } from "miniflare";
import { describe, expect, it } from "vitest";
import worker from "../src/entrypoint";
import { boundedBody } from "../src/http";
import type { Env } from "../src/types";
import { incompleteChunkedRequest } from "./support/incomplete_chunked_request";

const limit = 4096;
const bootstrap = "synthetic-registration-bootstrap-0000000000";
const registrationToken = "synthetic-registration-token-0000000000000";
const adminToken = "synthetic-admin-token-00000000000000000000";
const fakeInvite = `CSINV-${"a".repeat(32)}`;
const modes = ["open", "token", "invite"] as const;
type Mode = typeof modes[number];
const paths = ["/accounts", "/admin/invites"] as const;

function credentials(mode: Mode, path: typeof paths[number], invite = fakeInvite): Record<string, string> {
  const token = path === "/admin/invites" ? adminToken
    : mode === "token" ? registrationToken : mode === "invite" ? invite : null;
  return token ? { authorization: `Bearer ${token}` } : {};
}

// A source that has more data after crossing the limit. No prefetch: observe
// the consumer's exact reads, and require cancellation instead of full drain.
function chunks() {
  const sizes = [limit / 2, limit / 2 + 1, 12000];
  let pulls = 0;
  let cancelled = false;
  const body = new ReadableStream<Uint8Array>({
    pull(controller) {
      const size = sizes[pulls++];
      if (size === undefined) { controller.close(); return; }
      controller.enqueue(new Uint8Array(size).fill(97));
    },
    cancel() { cancelled = true; },
  }, { highWaterMark: 0 });
  return { body, get pulls() { return pulls; }, get cancelled() { return cancelled; } };
}

function mockEnv(mode: Mode) {
  let prepares = 0;
  let writes = 0;
  const statement = {
    bind: (..._values: unknown[]) => statement,
    run: async () => { writes++; return { success: true, meta: { changes: 1 } }; },
    first: async <T>() => null as T | null,
  };
  const env: Env = {
    DB: { prepare: (_query: string) => { prepares++; return statement as unknown as D1PreparedStatement; } } as unknown as D1Database,
    FIREFLIES_WEBHOOK_SECRET: "synthetic-webhook-not-production",
    DEVICE_API_TOKEN: bootstrap,
    ACCOUNT_REGISTRATION_MODE: mode,
    ACCOUNT_REGISTRATION_TOKEN: registrationToken,
    RELAY_ADMIN_TOKEN: adminToken,
  };
  return { env, get prepares() { return prepares; }, get writes() { return writes; } };
}

describe("registration entrypoint stream admission", () => {
  for (const path of paths) {
    it(`${path}: an exactly 4 KiB body remains admissible`, async () => {
      const fixture = mockEnv("token");
      const response = await worker.fetch(new Request(`https://relay.test${path}`, {
        method: "POST", headers: credentials("token", path), body: " ".repeat(limit),
      }), fixture.env);
      expect(response.status).toBe(201);
      expect(fixture.writes).toBe(1);
    });
  }
  for (const mode of modes) for (const path of paths) {
    it(`${mode} ${path}: declared oversized length is rejected before DB`, async () => {
      const fixture = mockEnv(mode);
      const stream = chunks();
      const request = new Request(`https://relay.test${path}`, {
        method: "POST",
        headers: { ...credentials(mode, path), "content-length": String(limit + 1) },
        body: stream.body, duplex: "half",
      } as RequestInit & { duplex: "half" });
      const response = await worker.fetch(request, fixture.env);
      expect(response.status).toBe(413);
      expect(await response.json()).toEqual({ error: "payload_too_large" });
      expect(stream.pulls).toBe(0);
      expect(fixture.prepares).toBe(0);
      expect(fixture.writes).toBe(0);
    });
    it(`${mode} ${path}: chunked oversize is cancelled at first crossing, before DB`, async () => {
      const fixture = mockEnv(mode);
      const stream = chunks();
      const request = new Request(`https://relay.test${path}`, {
        method: "POST", headers: credentials(mode, path), body: stream.body,
        duplex: "half",
      } as RequestInit & { duplex: "half" });
      expect(request.headers.has("content-length")).toBe(false);
      const response = await worker.fetch(request, fixture.env);
      expect(response.status).toBe(413);
      expect(await response.json()).toEqual({ error: "payload_too_large" });
      expect(stream.pulls).toBe(2);
      expect(stream.cancelled).toBe(true);
      expect(fixture.prepares).toBe(0);
      expect(fixture.writes).toBe(0);
    });
  }
});

describe("stream cancellation cannot delay or replace body rejection", () => {
  for (const behavior of ["reject", "stall"] as const) {
    for (const path of ["/accounts", "/admin/invites", "/devices/enroll"] as const) {
      it(`${path}: a ${behavior}ing cancel still promptly returns 413 and releases the reader`, async () => {
        const fixture = mockEnv("token");
        let cancelled = false;
        let settled = false;
        let finishCancel: (() => void) | undefined;
        let pulls = 0;
        const body = new ReadableStream<Uint8Array>({
          pull(controller) {
            pulls++;
            // Legacy routes have a 64 KiB limit; registrations have 4 KiB.
            controller.enqueue(new Uint8Array(path === "/devices/enroll" ? (64 * 1024 + 1) : limit + 1));
          },
          cancel() {
            cancelled = true;
            if (behavior === "reject") {
              settled = true;
              return Promise.reject(new Error("synthetic cancel failure"));
            }
            return new Promise<void>((resolve) => {
              finishCancel = () => { settled = true; resolve(); };
            });
          },
        }, { highWaterMark: 0 });
        const request = new Request(`https://relay.test${path}`, {
          method: "POST",
          headers: path === "/devices/enroll" ? { authorization: `Bearer ${bootstrap}` } : credentials("token", path),
          body, duplex: "half",
        } as RequestInit & { duplex: "half" });
        let timeout: ReturnType<typeof setTimeout> | undefined;
        try {
          const response = await Promise.race([
            worker.fetch(request, fixture.env).catch(() => "rejected" as const),
            new Promise<"timed_out">((resolve) => { timeout = setTimeout(() => resolve("timed_out"), 250); }),
          ]);
          expect(response).toBeInstanceOf(Response);
          if (!(response instanceof Response)) throw new Error("Body rejection did not return a response");
          expect(response.status).toBe(413);
          expect(await response.json()).toEqual({ error: "payload_too_large" });
          expect(cancelled).toBe(true);
          if (behavior === "stall") expect(settled).toBe(false);
          expect(pulls).toBe(1);
          expect(request.body?.locked).toBe(false);
          expect(fixture.prepares).toBe(0);
          expect(fixture.writes).toBe(0);
          // Give a rejected teardown a task turn. Vitest will fail this suite
          // on an unhandled rejection, even if the response was successful.
          await new Promise<void>((resolve) => setTimeout(resolve, 0));
        } finally {
          if (timeout !== undefined) clearTimeout(timeout);
          finishCancel?.();
        }
      });
    }
  }
  it("bounded reader preserves normal multibyte JSON and releases the lock", async () => {
    const payload = JSON.stringify({ label: "Avaliação" });
    const bytes = new TextEncoder().encode(payload);
    const request = new Request("https://relay.test/normal", { method: "POST", body: payload });
    expect(await boundedBody(request, bytes.length)).toBe(payload);
    expect(request.body?.locked).toBe(false);
  });
});

describe("registration boundaries with bundled Worker and real isolated D1", () => {
  for (const mode of modes) {
    it(`${mode}: bounds protect account/invite rows and preserve valid registration`, async () => {
      const runtime = new Miniflare(convertV4MiniflareOptions({ workers: [{
        name: `registration-${mode}`, modules: true, scriptPath: "dist/entrypoint.js",
        compatibilityDate: "2026-09-01", d1Databases: ["DB"],
        bindings: { DEVICE_API_TOKEN: bootstrap, FIREFLIES_WEBHOOK_SECRET: "synthetic-local-only",
          ACCOUNT_REGISTRATION_MODE: mode, ACCOUNT_REGISTRATION_TOKEN: registrationToken,
          RELAY_ADMIN_TOKEN: adminToken },
      }] }));
      try {
        const db = await runtime.getD1Database("DB");
        for (const file of readdirSync("migrations").filter((name) => name.endsWith(".sql")).sort()) {
          for (const sql of readFileSync(`migrations/${file}`, "utf8").split(";").filter((sql) => sql.trim())) {
            await db.prepare(sql).run();
          }
        }
        const count = async (table: "sync_accounts" | "registration_invites") =>
          (await db.prepare(`SELECT COUNT(*) AS count FROM ${table}`).first<{ count: number }>())!.count;
        let invite = fakeInvite;
        let inviteId: string | null = null;
        const request = (path: string, init?: Parameters<Miniflare["dispatchFetch"]>[1]) =>
          runtime.dispatchFetch(`https://relay.test${path}`, init);
        if (mode === "invite") {
          const response = await request("/admin/invites", {
            method: "POST", headers: credentials(mode, "/admin/invites"), body: JSON.stringify({ expiresInHours: 2 }),
          });
          expect(response.status).toBe(201);
          const body = await response.json() as { code: string; id: string };
          invite = body.code;
          inviteId = body.id;
        }
        const beforeAccounts = await count("sync_accounts");
        const beforeInvites = await count("registration_invites");
        const url = await runtime.ready;
        for (const path of paths) {
          const headers = credentials(mode, path, invite);
          const declared = await request(path, {
            method: "POST", headers: { ...headers, "content-length": String(limit + 1) }, body: "x".repeat(limit + 1),
          });
          expect(declared.status).toBe(413);
          expect(await declared.json()).toEqual({ error: "payload_too_large" });
          // The genuine HTTP client sees a complete rejection while its
          // chunked upload is still open; do not make Undici's continued
          // upload after cancellation part of this Worker/D1 assertion.
          const streamed = await incompleteChunkedRequest(url, path, headers);
          expect(streamed.ended).toBe(false);
          expect(streamed.complete).toBe(true);
          expect(streamed.status).toBe(413);
          expect(JSON.parse(streamed.body)).toEqual({ error: "payload_too_large" });
          expect(await count("sync_accounts")).toBe(beforeAccounts);
          expect(await count("registration_invites")).toBe(beforeInvites);
          if (inviteId) {
            expect(await db.prepare("SELECT used_at FROM registration_invites WHERE id = ?").bind(inviteId).first("used_at")).toBeNull();
          }
        }
        expect(await count("sync_accounts")).toBe(beforeAccounts);
        expect(await count("registration_invites")).toBe(beforeInvites);
        if (inviteId) {
          expect(await db.prepare("SELECT used_at FROM registration_invites WHERE id = ?").bind(inviteId).first("used_at")).toBeNull();
        }
        // Account create normally has no body; a valid invite must still be usable.
        const accepted = await request("/accounts", { method: "POST", headers: credentials(mode, "/accounts", invite) });
        expect(accepted.status).toBe(201);
        expect(await accepted.json()).toMatchObject({ protocolVersion: 3 });
        expect(await count("sync_accounts")).toBe(beforeAccounts + 1);
        if (inviteId) {
          expect(await db.prepare("SELECT used_at FROM registration_invites WHERE id = ?").bind(inviteId).first("used_at")).not.toBeNull();
          const replay = await request("/accounts", { method: "POST", headers: credentials(mode, "/accounts", invite) });
          expect(replay.status).toBe(401);
        }
        const validAdmin = await request("/admin/invites", {
          method: "POST", headers: credentials(mode, "/admin/invites"), body: JSON.stringify({ expiresInHours: 4 }),
        });
        expect(validAdmin.status).toBe(201);
        expect(await count("registration_invites")).toBe(beforeInvites + 1);
      } finally { await runtime.dispose(); }
    }, 30000);
  }
});
