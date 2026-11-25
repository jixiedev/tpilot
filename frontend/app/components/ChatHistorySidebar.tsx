"use client";

import { useCallback, useEffect, useReducer, useState } from "react";
import { useAgent, useCopilotChatConfiguration } from "@copilotkit/react-core/v2";
import type { AbstractAgent } from "@ag-ui/client";
import { useDatabotSession } from "./DatabotSessionContext";
import { useAgentRefresh } from "./useAgentRefresh";
import { HistoryIcon } from "./icons";

type ThreadRow = {
  id: string;
  title: string;
  created_at: number;
  updated_at: number;
};

type ChatHistorySidebarProps = {
  /** Front agent whose threads are listed (`lead` / `databot`). */
  agentId: string;
  /** Clears the agent's in-memory view before another thread is shown. */
  resetAgentView: (agent: AbstractAgent) => void;
};

/**
 * Left column: the visitor's past conversations on this page, newest first.
 *
 * Picking one makes it the chat's explicit thread; CopilotChat then sends
 * `connect`, which the Next.js runner answers from the backend checkpoint
 * (messages, state, any pending gate). Rename and delete go through
 * `/api/threads/<agent>`. See docs/CHAT_OPTIMIZATION.md "Chat history sidebar".
 */
export function ChatHistorySidebar({ agentId, resetAgentView }: ChatHistorySidebarProps) {
  const config = useCopilotChatConfiguration();
  const { agent, isReady } = useAgent({ agentId });
  const { resetSessionUi } = useDatabotSession();
  const [threads, setThreads] = useState<ThreadRow[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [error, setError] = useState("");
  const [editing, setEditing] = useState<string | null>(null);
  const [reloadKey, reload] = useReducer((n: number) => n + 1, 0);
  const load = useCallback(() => reload(), []);
  useAgentRefresh(agent, isReady);
  const running = isReady && agent.isRunning;
  const activeId = config?.threadId;

  useEffect(() => {
    let cancelled = false;
    fetch(`/api/threads/${agentId}?limit=100`, { cache: "no-store" })
      .then(async (response) => {
        if (response.status === 401) throw new Error("Sign in again to see your chat history.");
        if (!response.ok) throw new Error("Couldn't load chat history.");
        return ((await response.json()) as { threads?: ThreadRow[] }).threads ?? [];
      })
      .then(
        (rows) => {
          if (cancelled) return;
          setThreads(rows);
          setError("");
          setLoaded(true);
        },
        (err: unknown) => {
          if (cancelled) return;
          setError(err instanceof Error && err.message ? err.message : "Couldn't load chat history.");
          setLoaded(true);
        },
      );
    return () => {
      cancelled = true;
    };
  }, [agentId, activeId, reloadKey]);

  // A run adds or bumps its thread on the backend: refresh at start and end.
  useEffect(() => {
    if (!isReady) return;
    const sub = agent.subscribe({
      onRunStartedEvent: () => load(),
      onRunFinishedEvent: () => load(),
      onRunFailed: () => load(),
    });
    return () => sub.unsubscribe();
  }, [agent, isReady, load]);

  const open = (id: string) => {
    if (running || !config) return;
    if (id === activeId && config.hasExplicitThreadId) return;
    if (isReady) resetAgentView(agent);
    resetSessionUi();
    config.setActiveThreadId(id);
  };

  const rename = async (id: string, title: string) => {
    setEditing(null);
    const trimmed = title.trim();
    const current = threads.find((t) => t.id === id);
    if (!trimmed || trimmed === current?.title) return;
    setThreads((rows) => rows.map((t) => (t.id === id ? { ...t, title: trimmed } : t)));
    const response = await fetch(`/api/threads/${agentId}/${encodeURIComponent(id)}`, {
      method: "PATCH",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ title: trimmed }),
    });
    if (!response.ok) setError("Couldn't rename that chat.");
    load();
  };

  const remove = async (row: ThreadRow) => {
    if (!window.confirm(`Delete "${row.title}"? This can't be undone.`)) return;
    const response = await fetch(`/api/threads/${agentId}/${encodeURIComponent(row.id)}`, {
      method: "DELETE",
    });
    if (!response.ok) {
      setError("Couldn't delete that chat.");
      return;
    }
    if (row.id === activeId && config) {
      config.startNewThread();
      if (isReady) resetAgentView(agent);
      resetSessionUi();
    }
    load();
  };

  return (
    <nav className="chat-history" aria-label="Chat history" data-testid="chat-history">
      <header className="chat-history-head">
        <HistoryIcon size={14} />
        <h2>History</h2>
      </header>
      {error ? <p className="chat-history-error">{error}</p> : null}
      {loaded && !threads.length && !error ? (
        <p className="chat-history-empty">Your conversations will show up here.</p>
      ) : null}
      <ul className="chat-history-list">
        {threads.map((row) => {
          const active = row.id === activeId;
          return (
            <li key={row.id} className={"chat-history-item" + (active ? " is-active" : "")}>
              {editing === row.id ? (
                <input
                  className="chat-history-rename"
                  defaultValue={row.title}
                  autoFocus
                  onFocus={(e) => e.currentTarget.select()}
                  aria-label="Chat title"
                  maxLength={200}
                  onBlur={(e) => void rename(row.id, e.currentTarget.value)}
                  onKeyDown={(e) => {
                    if (e.key === "Enter") e.currentTarget.blur();
                    if (e.key === "Escape") setEditing(null);
                  }}
                />
              ) : (
                <button
                  type="button"
                  className="chat-history-open"
                  onClick={() => open(row.id)}
                  onDoubleClick={() => setEditing(row.id)}
                  disabled={running && !active}
                  aria-current={active ? "true" : undefined}
                  title={running && !active ? "Wait for the current run to finish" : row.title}
                >
                  <span className="chat-history-title">{row.title}</span>
                  <span className="chat-history-time">{relativeTime(row.updated_at)}</span>
                </button>
              )}
              <span className="chat-history-actions">
                <button
                  type="button"
                  onClick={() => setEditing(row.id)}
                  aria-label={`Rename ${row.title}`}
                  title="Rename"
                >
                  <PencilGlyph />
                </button>
                <button
                  type="button"
                  onClick={() => void remove(row)}
                  disabled={running && active}
                  aria-label={`Delete ${row.title}`}
                  title="Delete"
                >
                  <TrashGlyph />
                </button>
              </span>
            </li>
          );
        })}
      </ul>
    </nav>
  );
}

/** "just now", "5m", "3h", "2d", else a date. `seconds` is a Unix timestamp. */
function relativeTime(seconds: number): string {
  const diff = Date.now() / 1000 - seconds;
  if (diff < 60) return "just now";
  if (diff < 3600) return `${Math.floor(diff / 60)}m`;
  if (diff < 86400) return `${Math.floor(diff / 3600)}h`;
  if (diff < 7 * 86400) return `${Math.floor(diff / 86400)}d`;
  return new Date(seconds * 1000).toLocaleDateString(undefined, { month: "short", day: "numeric" });
}

function PencilGlyph() {
  return (
    <svg width={13} height={13} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={1.9}
      strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
      <path d="M4 20h4L19 9l-4-4L4 16Z" />
      <path d="m13.5 6.5 4 4" />
    </svg>
  );
}

function TrashGlyph() {
  return (
    <svg width={13} height={13} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={1.9}
      strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
      <path d="M4 7h16M9 7V4.5h6V7M6.5 7l1 13h9l1-13" />
    </svg>
  );
}
