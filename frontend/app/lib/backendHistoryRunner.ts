/**
 * CopilotKit runner whose `connect` replays a thread from the backend's checkpoint.
 *
 * `CopilotChat` sends `connect` when the chat switches to an explicit thread id
 * (the history sidebar calls `setActiveThreadId`). `InMemoryAgentRunner` alone
 * only knows threads run since this Next.js process started, and it shares them
 * with every visitor. Here the backend answers instead
 * (`GET /agui/<agent>/threads/<id>/events`): it checks the visitor owns the
 * thread and returns state, messages and any pending gate as AG-UI events. Only
 * a thread that is running right now in this process is joined live through the
 * in-memory runner, after the same ownership check.
 *
 * See docs/CHAT_OPTIMIZATION.md "Chat history sidebar".
 */

import type { BaseEvent } from "@ag-ui/client";
import { InMemoryAgentRunner } from "@copilotkit/runtime/v2";
import { Observable } from "rxjs";
import { AGUI_BACKEND_URL } from "./auth";

type ConnectRequest = Parameters<InMemoryAgentRunner["connect"]>[0];

export class BackendHistoryRunner extends InMemoryAgentRunner {
  connect(request: ConnectRequest): Observable<BaseEvent> {
    return new Observable<BaseEvent>((subscriber) => {
      let inner: { unsubscribe(): void } | undefined;
      const abort = new AbortController();

      (async () => {
        const events = await this.fetchReplay(request, abort.signal);
        if (abort.signal.aborted) return;
        if (events === null) {
          // Not found, not the visitor's, or the backend is down: show nothing.
          subscriber.complete();
          return;
        }
        if (await this.isRunning({ threadId: request.threadId })) {
          inner = super.connect(request).subscribe(subscriber);
          return;
        }
        for (const event of events) subscriber.next(event);
        subscriber.complete();
      })().catch((error) => {
        if (!abort.signal.aborted) subscriber.error(error);
      });

      return () => {
        abort.abort();
        inner?.unsubscribe();
      };
    });
  }

  private async fetchReplay(request: ConnectRequest, signal: AbortSignal): Promise<BaseEvent[] | null> {
    const agentId = request.agentId;
    if (!agentId) return null;
    const url = `${AGUI_BACKEND_URL}/${encodeURIComponent(agentId)}/threads/${encodeURIComponent(
      request.threadId,
    )}/events`;
    try {
      // `request.headers` already holds the agent's Authorization header and the
      // browser's forwarded x-* headers (CopilotKit merges them for connect).
      const response = await fetch(url, { headers: request.headers ?? {}, signal, cache: "no-store" });
      if (!response.ok) {
        if (response.status !== 404) {
          console.error(`history replay for ${request.threadId} failed: HTTP ${response.status}`);
        }
        return null;
      }
      const body = (await response.json()) as { events?: BaseEvent[] };
      return body.events ?? [];
    } catch (error) {
      if (!signal.aborted) console.error(`history replay for ${request.threadId} failed`, error);
      return null;
    }
  }
}
