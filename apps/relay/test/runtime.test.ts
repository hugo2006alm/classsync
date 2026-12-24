import { readFileSync, readdirSync } from "node:fs";
import { Miniflare, convertV4MiniflareOptions } from "miniflare";
import { afterAll, beforeAll, describe, expect, it, vi } from "vitest";
import { notifyDevices, notifyAccountDevices, retryPendingDeliveries } from "../src/firebase";
import worker from "../src/index";
import type { Env } from "../src/types";

describe("real Worker and D1", () => {
  let runtime: Miniflare;
  let db: Awaited<ReturnType<Miniflare["getD1Database"]>>;
  const bootstrap = "local-test-bootstrap-credential-0000000000";
  const headers = (device: string) => ({
    authorization: `Bearer credential-for-${device}-0000000000000000`,
    "x-classsync-device-id": device,
    "content-type": "application/json",
  });
  const request = (path: string, init?: Parameters<Miniflare["dispatchFetch"]>[1]) =>
    runtime.dispatchFetch(`https://relay.test${path}`, init);

  beforeAll(async () => {
    runtime = new Miniflare(convertV4MiniflareOptions({
      workers: [{
      name: "relay",
      modules: true,
      scriptPath: "dist/entrypoint.js",
      compatibilityDate: "2026-09-01",
      d1Databases: ["DB", "UPGRADE"],
      bindings: { DEVICE_API_TOKEN: bootstrap, FIREFLIES_WEBHOOK_SECRET: "local-test-only" },
      }],
    }));
    db = await runtime.getD1Database("DB");
    for (const name of readdirSync("migrations").filter((name) => name.endsWith(".sql")).sort()) {
      for (const sql of readFileSync(`migrations/${name}`, "utf8").split(";").filter((sql) => sql.trim())) {
        await db.prepare(sql).run();
      }
    }
    for (const device of ["device-one", "device-two"]) {
      expect((await request("/devices/enroll", {
        method: "POST", headers: { authorization: `Bearer ${bootstrap}` },
        body: JSON.stringify({ deviceId: device, credential: `credential-for-${device}-0000000000000000` }),
      })).status).toBe(200);
    }
  }, 30000);
  afterAll(async () => { await runtime?.dispose(); });

  it("migration 0009 preserves v8 legacy and account canonical claims", async () => {
    const upgrade = await runtime.getD1Database("UPGRADE");
    const names = readdirSync("migrations").filter((name) => name.endsWith(".sql")).sort();
    const apply = async (name: string) => {
      for (const sql of readFileSync(`migrations/${name}`, "utf8").split(";").filter((sql) => sql.trim())) {
        await upgrade.prepare(sql).run();
      }
    };
    for (const name of names.filter((name) => name < "0009")) await apply(name);
    await upgrade.prepare("INSERT INTO relay_device_auth (id,credential_hash,created_at,updated_at) VALUES ('old-device','synthetic','2026','2026')").run();
    await upgrade.prepare("INSERT INTO processing_claims (fireflies_transcript_id,device_id,lease_expires_at,status,notion_page_id,updated_at) VALUES ('old-recording','old-device','2026','completed','old-page','2026')").run();
    await upgrade.prepare("INSERT INTO sync_accounts (id,auth_hash,created_at) VALUES ('old-account','synthetic','2026')").run();
    await upgrade.prepare("INSERT INTO account_processing_claims (account_id,fireflies_transcript_id,device_id,lease_expires_at,status,notion_page_id,updated_at) VALUES ('old-account','old-recording','old-device','2026','completed','old-account-page','2026')").run();
    await apply(names.find((name)=>name.startsWith("0009"))!);
    expect(await upgrade.prepare("SELECT status,notion_page_id,publication_intent FROM processing_claims").first()).toEqual({status:"completed",notion_page_id:"old-page",publication_intent:null});
    expect(await upgrade.prepare("SELECT status,notion_page_id,publication_intent FROM account_processing_claims").first()).toEqual({status:"completed",notion_page_id:"old-account-page",publication_intent:null});
  });

  it("rejects malformed route escapes without a runtime exception", async () => {
    expect((await request("/claims/%ZZ", { method: "POST", headers: headers("device-one") })).status).toBe(400);
  });

  it("isolates account snapshots and rejects simultaneous first writers", async () => {
    const create = async () => {
      const response = await request("/accounts", { method: "POST", headers: { authorization: `Bearer ${bootstrap}` } });
      expect(response.status).toBe(201);
      const account = await response.json() as { accountId: string; authSecret: string };
      return { authorization: `Bearer ${account.authSecret}`, "x-classsync-account-id": account.accountId,
        "x-classsync-device-id": "account-device-one", "content-type": "application/json" };
    };
    const first = await create();
    const second = await create();
    const writes = await Promise.all(["one", "two"].map((ciphertext) => request("/account/sync/config", {
      method: "PUT", headers: first, body: JSON.stringify({ baseRevision: 0, ciphertext, nonce: "test", schemaVersion: 2 }),
    })));
    expect(writes.map((response) => response.status).sort()).toEqual([200, 409]);
    const isolated = await request("/account/sync/config", { headers: second });
    expect(await isolated.json()).toEqual({ revision: 0 });
    expect((await request("/account/sync/config", { headers: { ...second, "x-classsync-account-id": first["x-classsync-account-id"] } })).status).toBe(401);
    const body = JSON.stringify({ pushToken: "account-owned-push-token-00000000000000", platform: "android" });
    expect((await request("/account/devices/register", { method: "POST", headers: first, body })).status).toBe(200);
    expect((await request("/account/devices/register", { method: "POST", headers: second, body })).status).toBe(409);
    await request("/account/devices/register", { method: "DELETE", headers: second, body });
    expect(await db.prepare("SELECT account_id FROM relay_devices WHERE push_token = ?").bind("account-owned-push-token-00000000000000").first("account_id")).toBe(first["x-classsync-account-id"]);
  });

  it("isolates academic snapshots from legacy configuration and jobs", async () => {
    const create = async () => {
      const response = await request("/accounts", {
        method: "POST", headers: { authorization: `Bearer ${bootstrap}` },
      });
      expect(response.status).toBe(201);
      const account = await response.json() as { accountId: string; authSecret: string };
      return { authorization: `Bearer ${account.authSecret}`, "x-classsync-account-id": account.accountId,
        "x-classsync-device-id": "academic-device-one", "content-type": "application/json" };
    };
    const first = await create();
    const otherDevice = { ...first, "x-classsync-device-id": "academic-device-two" };
    const second = await create();
    const read = (scope: string, accountHeaders = first) => request(`/account/sync/${scope}`, { headers: accountHeaders });
    const write = (scope: string, baseRevision: number, ciphertext: string, accountHeaders = first) => request(`/account/sync/${scope}`, {
      method: "PUT", headers: accountHeaders,
      body: JSON.stringify({ baseRevision, ciphertext, nonce: "test", schemaVersion: 1 }),
    });
    expect(await (await read("academic")).json()).toEqual({ revision: 0 });
    // Existing clients keep writing their own legacy scopes; this cannot replace the academic record.
    expect((await write("config", 0, "config-v1")).status).toBe(200);
    expect((await write("jobs", 0, "jobs-v1")).status).toBe(200);
    const outcomes = await Promise.all([
      write("academic", 0, "academic-one"),
      write("academic", 0, "academic-two", otherDevice),
    ]);
    expect(outcomes.map((item) => item.status).sort()).toEqual([200, 409]);
    const initial = await (await read("academic", otherDevice)).json() as { revision: number; ciphertext: string };
    expect(initial.revision).toBe(1);
    expect(["academic-one", "academic-two"]).toContain(initial.ciphertext);
    expect((await write("jobs", 1, "jobs-v2")).status).toBe(200);
    expect((await write("config", 1, "config-v2")).status).toBe(200);
    expect((await read("academic")).status).toBe(200);
    expect(await (await read("academic")).json()).toMatchObject(initial);
    expect((await write("academic", 0, "stale")).status).toBe(409);
    expect((await write("academic", 1, "academic-merged", otherDevice)).status).toBe(200);
    expect(await (await read("academic")).json()).toMatchObject({ revision: 2, ciphertext: "academic-merged" });
    expect(await (await read("jobs")).json()).toMatchObject({ revision: 2, ciphertext: "jobs-v2" });
    expect(await (await read("config")).json()).toMatchObject({ revision: 2, ciphertext: "config-v2" });
    expect(await (await read("academic", second)).json()).toEqual({ revision: 0 });
    const impersonation = { ...second, "x-classsync-account-id": first["x-classsync-account-id"] };
    expect((await read("academic", impersonation)).status).toBe(401);
    expect((await write("academic", 2, "cross-account-write", impersonation)).status).toBe(401);
    expect((await write("academic", 2, "x".repeat(700 * 1024 + 1))).status).toBe(400);
    expect((await read("unknown-scope")).status).toBe(400);
    expect(await (await read("academic")).json()).toMatchObject({ revision: 2, ciphertext: "academic-merged" });
  });

  it("keeps academic schema version monotonic while legacy scope semantics are unchanged", async () => {
    const response = await request("/accounts", {
      method: "POST", headers: { authorization: `Bearer ${bootstrap}` },
    });
    expect(response.status).toBe(201);
    const account = await response.json() as { accountId: string; authSecret: string };
    const headers = { authorization: `Bearer ${account.authSecret}`,
      "x-classsync-account-id": account.accountId, "x-classsync-device-id": "schema-test-a",
      "content-type": "application/json" };
    const write = (scope: string, revision: number, version: number, ciphertext: string) => request(`/account/sync/${scope}`, {
      method: "PUT", headers,
      body: JSON.stringify({ baseRevision: revision, schemaVersion: version, ciphertext, nonce: "opaque" }),
    });
    const read = () => request("/account/sync/academic", { headers });
    const empty = await read();
    expect(empty.headers.get("x-classsync-academic-max-schema")).toBe("2");
    expect(await empty.json()).toEqual({revision:0});
    expect((await request("/account/sync/config", {headers})).headers.get("x-classsync-academic-max-schema")).toBeNull();
    expect((await write("academic",0,1,"opaque-v1")).status).toBe(200);
    expect((await write("academic",1,2,"opaque-v2")).status).toBe(200);
    expect(await (await read()).json()).toMatchObject({revision:2,schema_version:2,ciphertext:"opaque-v2"});
    const rejected = await write("academic",2,1,"downgrade-at-valid-revision");
    expect(rejected.status).toBe(412);
    expect(await rejected.json()).toMatchObject({error:"academic_schema_downgrade",revision:2,schema_version:2});
    expect((await write("academic",1,1,"stale-v1")).status).toBe(409);
    expect(await (await read()).json()).toMatchObject({revision:2,schema_version:2,ciphertext:"opaque-v2"});
    expect((await write("academic",2,2,"next-v2")).status).toBe(200);
    expect((await write("config",0,4,"legacy-config")).status).toBe(200);
    expect((await write("config",1,3,"legacy-client")).status).toBe(200);
    expect((await write("jobs",0,2,"legacy-jobs")).status).toBe(200);
    expect((await write("jobs",1,1,"legacy-client")).status).toBe(200);
    expect(await (await read()).json()).toMatchObject({revision:3,schema_version:2,ciphertext:"next-v2"});
    expect((await write("academic",3,0,"invalid")).status).toBe(400);
    expect((await write("academic",3,3,"future-unsupported")).status).toBe(400);
    expect((await write("academic",Number.MAX_SAFE_INTEGER,2,"invalid-revision")).status).toBe(400);
    expect(await (await read()).json()).toMatchObject({revision:3,schema_version:2,ciphertext:"next-v2"});
  });

  it("records signed account webhook tests for source status", async () => {
    const created = await request("/accounts", {
      method: "POST",
      headers: { authorization: `Bearer ${bootstrap}` },
    });
    const account = await created.json() as { accountId: string; authSecret: string };
    const accountHeaders = {
      authorization: `Bearer ${account.authSecret}`,
      "x-classsync-account-id": account.accountId,
      "x-classsync-device-id": "webhook-status-device",
    };
    const firstConfig = await (await request("/account/webhook-config", {
      headers: accountHeaders,
    })).json() as { webhookUrl: string; signingSecret: string; lastReceivedAt: string | null };
    expect(firstConfig.lastReceivedAt).toBeNull();

    const body = JSON.stringify({ event: "test" });
    const key = await crypto.subtle.importKey(
      "raw",
      new TextEncoder().encode(firstConfig.signingSecret),
      { name: "HMAC", hash: "SHA-256" },
      false,
      ["sign"],
    );
    const digest = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(body));
    const signature = `sha256=${Buffer.from(digest).toString("hex")}`;
    expect((await runtime.dispatchFetch(firstConfig.webhookUrl, {
      method: "POST",
      headers: { "x-hub-signature": signature, "content-type": "application/json" },
      body,
    })).status).toBe(200);

    const status = await (await request("/account/webhook-config", {
      headers: accountHeaders,
    })).json() as { lastReceivedAt: string | null; lastEventType: string | null };
    expect(status.lastReceivedAt).not.toBeNull();
    expect(status.lastEventType).toBe("test");
  });

  it("does not let a different legacy device delete a push registration", async () => {
    const body = JSON.stringify({ pushToken: "push-token-owned-by-device-one-0000000000", platform: "android" });
    expect((await request("/devices/register", { method: "POST", headers: headers("device-one"), body })).status).toBe(200);
    await request("/devices/register", { method: "DELETE", headers: headers("device-two"), body });
    expect(await db.prepare("SELECT id FROM relay_devices WHERE device_id = 'device-one'").first()).not.toBeNull();
  });

  it("does not let a different legacy device take over a push registration", async () => {
    const body = JSON.stringify({ pushToken: "another-push-token-owned-by-one-00000000", platform: "android" });
    await request("/devices/register", { method: "POST", headers: headers("device-one"), body });
    expect((await request("/devices/register", { method: "POST", headers: headers("device-two"), body })).status).toBe(409);
  });

  it("only one device acquires a transcript; another cannot complete it", async () => {
    const results = await Promise.all(["device-one", "device-two"].map(async (device) => {
      const response = await request("/claims/lecture-concurrent", { method: "POST", headers: headers(device) });
      return { device, claim: await response.json() as { acquired: boolean } };
    }));
    expect(results.filter((result) => result.claim.acquired)).toHaveLength(1);
    const loser = results.find((result) => !result.claim.acquired)!.device;
    expect((await request("/claims/lecture-concurrent/complete", {
      method: "POST", headers: headers(loser), body: JSON.stringify({ notionPageId: "page-one" }),
    })).status).toBe(409);
  });

  it("reserves initial publication exactly once across lease takeover", async () => {
    const path = "/claims/publication-loss";
    const intent = "12345678-1234-4234-8234-123456789abc";
    const different = "12345678-1234-4234-8234-123456789abd";
    const op = (device: string, action: string, id: string) => request(path + "/publication", {
      method: "POST", headers: headers(device), body: JSON.stringify({ action, intent: id }),
    });
    await request(path, { method: "POST", headers: headers("device-one") });
    expect(await (await op("device-one", "reserve", intent)).json()).toEqual({ createAllowed: true });
    expect(await (await op("device-one", "reserve", intent)).json()).toEqual({ createAllowed: false });
    expect((await op("device-two", "release", intent)).status).toBe(409);
    expect((await op("device-one", "release", different)).status).toBe(409);
    await db.prepare("UPDATE processing_claims SET lease_expires_at='2020-01-01' WHERE fireflies_transcript_id=?").bind("publication-loss").run();
    const old = await request(path, { method: "POST", headers: headers("device-two") });
    expect((await old.json() as { acquired: boolean }).acquired).toBe(false);
    expect((await request(path + "/complete", { method: "POST", headers: headers("device-one"),
      body: JSON.stringify({ notionPageId: "stale-client-page" }) })).status).toBe(409);
    const guarded = { ...headers("device-two"), "x-classsync-publication-guard": "1" };
    const takeover = await request(path, { method: "POST", headers: guarded });
    expect((await takeover.json() as { acquired: boolean }).acquired).toBe(true);
    expect(await (await op("device-two", "reserve", different)).json()).toEqual({ createAllowed: false });
    expect((await op("device-one", "release", intent)).status).toBe(409);
    expect((await request(path + "/complete", { method: "POST", headers: guarded,
      body: JSON.stringify({ notionPageId: "reconciled-page" }) })).status).toBe(200);
    expect((await request(path + "/complete", { method: "POST", headers: guarded,
      body: JSON.stringify({ notionPageId: "reconciled-page" }) })).status).toBe(200);
    expect((await request(path + "/complete", { method: "POST", headers: guarded,
      body: JSON.stringify({ notionPageId: "different-page" }) })).status).toBe(409);
  });

  it("scopes publication reservation to account and permits exact rejected intent release", async () => {
    const create = async () => {
      const account = await (await request("/accounts", { method: "POST", headers: { authorization: `Bearer ${bootstrap}` } })).json() as { accountId: string; authSecret: string };
      return { authorization: `Bearer ${account.authSecret}`, "x-classsync-account-id": account.accountId,
        "x-classsync-device-id": "account-device", "content-type": "application/json" };
    };
    const first = await create();
    const second = await create();
    const path = "/account/claims/identical-recording";
    const intent = "12345678-1234-4234-8234-123456789abc";
    const op = (accountHeaders: typeof first, action: string) => request(path + "/publication", {
      method: "POST", headers: accountHeaders, body: JSON.stringify({ action, intent }),
    });
    await request(path, { method: "POST", headers: first });
    expect(await (await op(first, "reserve")).json()).toEqual({ createAllowed: true });
    expect((await op(second, "release")).status).toBe(409);
    await request(path, { method: "POST", headers: second });
    expect(await (await op(second, "reserve")).json()).toEqual({ createAllowed: true });
    expect(await (await op(first, "release")).json()).toEqual({ released: true });
    expect(await (await op(first, "reserve")).json()).toEqual({ createAllowed: true });
    expect(await (await op(second, "reserve")).json()).toEqual({ createAllowed: false });
  });

  it("rejects empty completion page IDs", async () => {
    await request("/claims/lecture-empty", { method: "POST", headers: headers("device-one") });
    expect((await request("/claims/lecture-empty/complete", {
      method: "POST", headers: headers("device-one"), body: JSON.stringify({ notionPageId: "" }),
    })).status).toBe(400);
  });

  it("reopens a completed claim only for its existing page and keeps one owner", async () => {
    await request("/claims/reprocess", { method: "POST", headers: headers("device-one") });
    await request("/claims/reprocess/complete", { method: "POST", headers: headers("device-one"), body: JSON.stringify({ notionPageId: "existing-page" }) });
    const wrong = await request("/claims/reprocess", { method: "POST", headers: { ...headers("device-two"), "x-classsync-reprocess-page-id": "wrong-page" } });
    expect((await wrong.json() as { acquired: boolean }).acquired).toBe(false);
    const reopened = await request("/claims/reprocess", { method: "POST", headers: { ...headers("device-two"), "x-classsync-reprocess-page-id": "existing-page" } });
    expect((await reopened.json() as { acquired: boolean }).acquired).toBe(true);
    const busy = await request("/claims/reprocess", { method: "POST", headers: { ...headers("device-one"), "x-classsync-reprocess-page-id": "existing-page" } });
    expect((await busy.json() as { acquired: boolean }).acquired).toBe(false);
  });

  it("bounds streamed webhook bodies before buffering", async () => {
    expect((await request("/webhooks/fireflies", { method: "POST", body: "x".repeat(65537) })).status).toBe(413);
  });

  it("cleanup retains a revoked identity while its claim still references it", async () => {
    await db.prepare("INSERT INTO relay_device_auth (id, credential_hash, created_at, updated_at, revoked_at) VALUES ('old-device', 'hash', '2020-01-01', '2020-01-01', '2020-01-01')").run();
    await db.prepare("INSERT INTO processing_claims (fireflies_transcript_id, device_id, lease_expires_at, status, updated_at) VALUES ('old-claim', 'old-device', '2020-01-01', 'processing', '2020-01-01')").run();
    await worker.scheduled({} as ScheduledController, { DB: db } as unknown as Env);
    expect(await db.prepare("SELECT id FROM relay_device_auth WHERE id = 'old-device'").first()).not.toBeNull();
  });

  it("isolates legacy pushes and persists account push failures for retry", async () => {
    const pair = await crypto.subtle.generateKey({ name: "RSASSA-PKCS1-v1_5", modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: "SHA-256" }, true, ["sign", "verify"]);
    const key = Buffer.from(await crypto.subtle.exportKey("pkcs8", pair.privateKey)).toString("base64");
    const env = { DB: db, FIREBASE_SERVICE_ACCOUNT_JSON: JSON.stringify({ project_id: "local-test", client_email: "local@test.invalid", private_key: `-----BEGIN PRIVATE KEY-----\n${key}\n-----END PRIVATE KEY-----` }) } as unknown as Env;
    const now = new Date().toISOString();
    await db.prepare("INSERT INTO sync_accounts (id, auth_hash, created_at) VALUES ('account-push-test', 'test', ?)").bind(now).run();
    await db.prepare("INSERT INTO relay_devices (id, push_token, platform, created_at, updated_at, device_id, account_id) VALUES ('account-push-device', 'private-account-push-token', 'android', ?, ?, 'device-account', 'account-push-test')").bind(now, now).run();
    await db.prepare("INSERT INTO relay_events (id, fireflies_transcript_id, event_type, received_at) VALUES ('push-event', 'push-meeting', 'meeting.transcribed', ?)").bind(now).run();
    await db.prepare("INSERT INTO account_relay_events (id, account_id, fireflies_transcript_id, event_type, received_at) VALUES ('account-push-event', 'account-push-test', 'account-meeting', 'meeting.transcribed', ?)").bind(now).run();
    const tokens: string[] = [];
    vi.stubGlobal("fetch", async (url: string, init?: RequestInit) => {
      if (url.includes("oauth2")) return Response.json({ access_token: "local-access-token", expires_in: 3600 });
      tokens.push(JSON.parse(String(init?.body)).message.token);
      return Response.json({ error: { status: "UNAVAILABLE" } }, { status: 503 });
    });
    try {
      await notifyDevices(env, { id: "push-event", transcriptId: "push-meeting", eventType: "meeting.transcribed" });
      expect(tokens).not.toContain("private-account-push-token");
      await notifyAccountDevices(env, "account-push-test", { id: "account-push-event", transcriptId: "account-meeting", eventType: "meeting.transcribed" });
      expect(await db.prepare("SELECT status FROM account_push_deliveries WHERE event_id = 'account-push-event'").first("status")).toBe("retry");
      // Simulate process death after persisting sending, then retry through the scheduler boundary.
      await db.prepare("UPDATE account_push_deliveries SET status = 'sending', updated_at = '2020-01-01' WHERE event_id = 'account-push-event'").run();
      vi.stubGlobal("fetch", async () => Response.json({ name: "delivered" }));
      await retryPendingDeliveries(env);
      expect(await db.prepare("SELECT status FROM account_push_deliveries WHERE event_id = 'account-push-event'").first("status")).toBe("delivered");
    } finally { vi.unstubAllGlobals(); }
  });
});
