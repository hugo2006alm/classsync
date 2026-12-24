import { request } from "node:http";
import type { IncomingMessage } from "node:http";

// Observe the actual HTTP response without uploading an EOF. In Miniflare's
// Undici dispatchFetch wrapper, an early response can race the wrapper's
// continuing outgoing upload and surface EPIPE rather than the response.
// Errors and timeouts on this actual local HTTP socket still fail the test.
export function incompleteChunkedRequest(url: URL, path: string, headers: Record<string, string>) {
  return new Promise<{ status: number | undefined; body: string; ended: boolean; complete: boolean }>((resolve, reject) => {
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
          complete: response.complete,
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
