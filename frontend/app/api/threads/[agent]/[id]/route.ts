import { NextRequest, NextResponse } from "next/server";
import { proxyThreads } from "../../../../lib/threads";

type Context = { params: Promise<{ agent: string; id: string }> };

/** Rename a thread: `{"title": "..."}`. */
export async function PATCH(request: NextRequest, ctx: Context) {
  const { agent, id } = await ctx.params;
  let body: { title?: unknown };
  try {
    body = await request.json();
  } catch {
    return NextResponse.json({ error: "invalid JSON body" }, { status: 400 });
  }
  if (typeof body.title !== "string") {
    return NextResponse.json({ error: "title must be a string" }, { status: 400 });
  }
  return proxyThreads(request, agent, `/${encodeURIComponent(id)}`, {
    method: "PATCH",
    body: JSON.stringify({ title: body.title }),
  });
}

/** Delete a thread and its checkpoints. */
export async function DELETE(request: NextRequest, ctx: Context) {
  const { agent, id } = await ctx.params;
  return proxyThreads(request, agent, `/${encodeURIComponent(id)}`, { method: "DELETE" });
}
