//
//  draft.ts
//  server/api
//
//  A Vercel function: an OpenAI-compatible chat-completions proxy for Groq.
//
//  Why it exists: the apps speak the OpenAI chat-completions dialect (that
//  is the wire protocol Core owns - AIDraftRemoteProtocol), and Groq speaks
//  it too. So the function is a pass-through that adds the two things the
//  app must not carry: the provider key and the model.
//
//  The answer goes back unchanged. The app's parser knows this envelope
//  (choices[0].message.content), so nothing in the client changes when the
//  provider behind it changes.
//
//  The function never logs the key, the prompt or the answer: the note text
//  is the user's, and the proxy sees all of it.
//
//  This file is intentionally self-contained: Vercel deploys api functions
//  per file, and a shared `_lib.ts` import was not traced into the
//  production bundle (ERR_MODULE_NOT_FOUND in runtime logs). Duplicating
//  the small helpers below is cheaper than a broken proxy.
//
//  Security: unlike the original version, this endpoint requires a Firebase
//  ID token (Bearer) and meters by the verified subject. The old XFF-based
//  rate limit was spoofable (reflection.ts documents the attack). A
//  deployment without a verifier or quota store fails closed (503).

import { createRemoteJWKSet, jwtVerify } from "jose";

const DEFAULT_GROQ_URL = "https://api.groq.com/openai/v1/chat/completions";
const DEFAULT_MODEL = "llama-3.3-70b-versatile";
const DEFAULT_MAX_TOKENS = 700;
const DEFAULT_DAILY_LIMIT = 50;

const JWKS_URL =
    "https://www.googleapis.com/robot/v1/metadata/jwk/securetoken@system.gserviceaccount.com";

/** Verifies a Firebase ID token and returns its subject (the user's uid). */
export interface TokenVerifier {
    verify(token: string): Promise<string>;
}

/** Counts one caller's drafts and returns the count after the new one. */
export interface QuotaCounter {
    increment(client: string): Promise<number>;
}

/** The Firebase verifier of one project: issuer, audience and signing keys pinned. */
export function firebaseVerifier(projectID: string): TokenVerifier {
    const jwks = createRemoteJWKSet(new URL(JWKS_URL));
    return {
        async verify(token: string): Promise<string> {
            const { payload } = await jwtVerify(token, jwks, {
                issuer: `https://securetoken.google.com/${projectID}`,
                audience: projectID,
                algorithms: ["RS256"],
            });
            if (!payload.sub) throw new Error("the token has no subject");
            return payload.sub;
        },
    };
}

/** Extracts a Bearer token from an Authorization header. */
function bearerToken(header: unknown): string {
    return typeof header === "string" && header.startsWith("Bearer ") ? header.slice(7).trim() : "";
}

/** The request's JSON body, however the platform delivered it. */
function parseBody(body: unknown): Record<string, unknown> | null {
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
function today(): string {
    return new Date().toISOString().slice(0, 10);
}

/** Two days, so yesterday's key outlives the day it belongs to. */
const KEY_TTL_SECONDS = 172800;

/** The caller is part of a Redis key, so keep it tame. */
function keyPart(client: string): string {
    return client.replace(/[^a-zA-Z0-9._:-]/g, "_").slice(0, 64);
}

function counterKey(client: string): string {
    return `mn:draft:${today()}:${keyPart(client)}`;
}

type Message = { role: string; content: string };

/** Only the fields the provider understands, with the sizes capped. */
function sanitizeMessages(value: unknown): Message[] {
    if (!Array.isArray(value)) return [];
    return value
        .filter((item): item is { role?: unknown; content?: unknown } =>
            !!item && typeof item === "object",
        )
        .map((item) => ({
            role: typeof item.role === "string" ? item.role : "user",
            content: typeof item.content === "string" ? item.content.slice(0, 8000) : "",
        }))
        .filter((message) => message.content.length > 0)
        .slice(0, 8);
}

/** The configured daily limit, or the default: only a whole number is honored. */
export function dailyLimitFrom(env: NodeJS.ProcessEnv = process.env): number {
    const raw = (env.DRAFT_DAILY_LIMIT ?? env.DAILY_LIMIT ?? "").trim();
    const parsed = Number(raw);
    // An explicit numeric 0 disables the limit; a typo, a fraction or a
    // negative falls back to the default, so public traffic stays metered.
    return raw !== "" && Number.isInteger(parsed) && parsed >= 0 ? parsed : DEFAULT_DAILY_LIMIT;
}

export function createHandler(deps: {
    verifier: TokenVerifier | null;
    counter: QuotaCounter | null;
}) {
    return async function handler(req: any, res: any): Promise<void> {
        if (req.method !== "POST") {
            res.setHeader("Allow", "POST");
            res.status(405).json({ error: "method_not_allowed" });
            return;
        }

        const apiKey = process.env.GROQ_API_KEY;
        if (!apiKey) {
            res.status(503).json({ error: "provider_unavailable" });
            return;
        }

        // Fail closed on configuration: a deployment without a verifier or
        // without a quota store refuses every request instead of serving
        // completions unauthenticated or uncounted.
        if (!deps.verifier) {
            res.status(503).json({ error: "auth_unavailable" });
            return;
        }
        if (!deps.counter) {
            res.status(503).json({ error: "quota_unavailable" });
            return;
        }

        const token = bearerToken(req.headers?.["authorization"]);
        if (!token) {
            res.status(401).json({ error: "unauthenticated" });
            return;
        }
        let subject: string;
        try {
            subject = await deps.verifier.verify(token);
        } catch {
            res.status(401).json({ error: "unauthenticated" });
            return;
        }

        const body = parseBody(req.body);
        const messages = sanitizeMessages(body?.messages);
        if (messages.length === 0) {
            res.status(400).json({ error: "bad_request" });
            return;
        }

        const limit = dailyLimitFrom();
        let count: number;
        try {
            count = await deps.counter.increment(subject);
        } catch {
            res.status(503).json({ error: "quota_unavailable" });
            return;
        }
        // The count and the limit, never the note: this is the whole audit trail.
        console.log(`draft count=${count} limit=${limit}`);
        if (limit > 0 && count > limit) {
            res.status(429).json({ error: "rate_limited" });
            return;
        }

        // The client may name a model; the proxy pins its own. The price of the
        // answer is the server's decision, not the caller's - unless the
        // deployment opted into letting clients choose, which only the model
        // comparison tool needs.
        const clientModel = process.env.GROQ_ALLOW_CLIENT_MODEL === "1"
            ? (typeof body?.model === "string" ? body.model : "")
            : "";
        const payload = {
            model: clientModel || process.env.GROQ_MODEL || DEFAULT_MODEL,
            messages,
            temperature: typeof body?.temperature === "number" ? body.temperature : 0.7,
            max_tokens: Number(process.env.GROQ_MAX_TOKENS ?? DEFAULT_MAX_TOKENS),
        };

        let upstream: Response;
        try {
            upstream = await fetch(process.env.GROQ_URL || DEFAULT_GROQ_URL, {
                method: "POST",
                headers: {
                    "Content-Type": "application/json",
                    Authorization: `Bearer ${apiKey}`,
                },
                body: JSON.stringify(payload),
                signal: AbortSignal.timeout(60_000),
            });
        } catch {
            res.status(502).json({ error: "provider_unavailable" });
            return;
        }

        // Passed through as it is: the app parses this envelope, and the status
        // tells it whether the provider was rate limited (429) or simply failed.
        const text = await upstream.text();
        res.status(upstream.status);
        res.setHeader("Content-Type", "application/json");
        res.send(text);
    };
}

// MARK: - The daily counter
//
// How many answers one caller got today.
//
// The daily cap has to hold between serverless instances: they come and go,
// so a counter kept in the instance's memory forgets everything the moment
// the instance is recycled. The count therefore lives in Redis when the
// deployment has one (Vercel KV / Upstash inject the REST endpoint and the
// token) and in memory when it has none - the old behaviour, kept for local
// runs and for deployments without a store.
//
// Only Redis is spoken to, never a socket: the REST API is one fetch away
// and needs no dependency.

/** The deployment's Redis counter, its keys namespaced for this endpoint. */
export function redisCounter(baseURL: string, token: string): QuotaCounter {
    const endpoint = `${baseURL.replace(/\/+$/, "")}/pipeline`;
    return {
        async increment(client: string): Promise<number> {
            const redisKey = counterKey(client);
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

/**
 * The counter the deployment gets: the store when it has one, memory when it
 * has not. The store's names are the ones Vercel KV and Upstash inject.
 */
export function counterFromEnv(env: NodeJS.ProcessEnv = process.env): QuotaCounter | null {
    const url = env.KV_REST_API_URL ?? env.UPSTASH_REDIS_REST_URL;
    const token = env.KV_REST_API_TOKEN ?? env.UPSTASH_REDIS_REST_TOKEN;
    if (url && token) {
        return redisCounter(url, token);
    }
    // No store configured — return null so the handler fails closed (503).
    // Local/dev runs that want an in-memory fallback can provide a custom
    // counter, but production must have Redis.
    return null;
}

/** The deployment's verifier, or null without a project id — which fails closed. */
export function verifierFromEnv(env: NodeJS.ProcessEnv = process.env): TokenVerifier | null {
    const projectID = env.FIREBASE_PROJECT_ID;
    return projectID ? firebaseVerifier(projectID) : null;
}

export const handler = createHandler({
    verifier: verifierFromEnv(),
    counter: counterFromEnv(),
});

export default handler;