//
//  _lib.ts
//  server/api
//
//  The helpers shared by the api functions. The leading underscore keeps
//  Vercel from deploying this file as a function of its own, and each
//  function bundles the files it imports.
//

/** The caller's address as the proxy sees it, or "unknown". */
export function clientKey(req: { headers?: Record<string, unknown> }): string {
    const forwarded = req.headers?.["x-forwarded-for"];
    const raw = Array.isArray(forwarded) ? forwarded[0] : forwarded;
    const ip = typeof raw === "string" ? raw.split(",")[0].trim() : "";
    return ip || "unknown";
}

/** The request's JSON body, however the platform delivered it. */
export function parseBody(body: unknown): Record<string, unknown> | null {
    if (typeof body === "string") {
        try {
            const parsed = JSON.parse(body);
            return parsed && typeof parsed === "object" ? (parsed as Record<string, unknown>) : null;
        } catch {
            return null;
        }
    }
    if (body && typeof body === "object") return body as Record<string, unknown>;
    return null;
}

/** The day a count belongs to, in UTC. */
export function today(): string {
    return new Date().toISOString().slice(0, 10);
}

// MARK: - The Redis counter
//
// Only Redis is spoken to, never a socket: the REST API is one fetch away
// and needs no dependency.

/** Two days, so yesterday's key outlives the day it belongs to. */
const KEY_TTL_SECONDS = 172800;

/** The caller is part of a Redis key, so keep it tame. */
function keyPart(client: string): string {
    return client.replace(/[^a-zA-Z0-9._:-]/g, "_").slice(0, 64);
}

function counterKey(prefix: string, client: string): string {
    return `${prefix}:${today()}:${keyPart(client)}`;
}

/**
 * The counter of a deployment with a store: one Redis key per client and
 * day, counted with INCR and kept from outliving its day with EXPIRE. The
 * prefix namespaces the key per endpoint (`mn:draft`, `mn:reflection`).
 */
export function redisCounter(
    baseURL: string,
    token: string,
    prefix: string,
): { increment(client: string): Promise<number> } {
    const endpoint = `${baseURL.replace(/\/+$/, "")}/pipeline`;
    return {
        async increment(client: string): Promise<number> {
            const redisKey = counterKey(prefix, client);
            const response = await fetch(endpoint, {
                method: "POST",
                headers: {
                    "Content-Type": "application/json",
                    Authorization: `Bearer ${token}`,
                },
                body: JSON.stringify([
                    ["INCR", redisKey],
                    ["EXPIRE", redisKey, KEY_TTL_SECONDS],
                ]),
            });
            if (!response.ok) {
                throw new Error(`the counter store answered ${response.status}`);
            }
            const body = (await response.json()) as { result?: unknown }[] | null;
            const count = Number(body?.[0]?.result);
            if (!Number.isFinite(count)) {
                throw new Error("the counter store answered without a count");
            }
            return count;
        },
    };
}
