/**
 * Server-side proxy for the backend's chat-history endpoints
 * (`tahoepilot/server/app.py`, `/agui/<agent>/threads`). Used by the route
 * handlers under `app/api/threads/`; never imported by client components.
 */

import { NextResponse } from "next/server";
import { AGUI_BACKEND_URL, backendAuthHeaders } from "./auth";

/** Front agents with a chat history; anything else is a 404 before reaching the backend. */
export const HISTORY_AGENTS = new Set(["lead", "databot"]);

export async function proxyThreads(
  request: Request,
  agent: string,
  path: string,
  init: { method: string; body?: string } = { method: "GET" },
): Promise<NextResponse> {
  if (!HISTORY_AGENTS.has(agent)) {
    return NextResponse.json({ error: "unknown agent" }, { status: 404 });
  }
  // Forward the visitor's identity: the session token, and the auth proxy's x-* user header.
  const headers: Record<string, string> = { ...backendAuthHeaders(request) };
  request.headers.forEach((value, key) => {
    if (key.toLowerCase().startsWith("x-")) headers[key] = value;
  });
  if (init.body !== undefined) headers["Content-Type"] = "application/json";

  let upstream: Response;
  try {
    upstream = await fetch(`${AGUI_BACKEND_URL}/${agent}/threads${path}`, {
      method: init.method,
      headers,
      body: init.body,
      cache: "no-store",
    });
  } catch {
    return NextResponse.json({ error: "backend unavailable" }, { status: 502 });
  }
  const text = await upstream.text();
  let payload: unknown = {};
  if (text) {
    try {
      payload = JSON.parse(text);
    } catch {
      payload = { error: text };
    }
  }
  return NextResponse.json(payload, { status: upstream.status });
}
