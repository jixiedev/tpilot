import { NextRequest } from "next/server";
import { proxyThreads } from "../../../lib/threads";

type Context = { params: Promise<{ agent: string }> };

/** The visitor's threads on one page (`lead` / `databot`), newest first. */
export async function GET(request: NextRequest, ctx: Context) {
  const { agent } = await ctx.params;
  const limit = request.nextUrl.searchParams.get("limit");
  const query = limit && /^\d+$/.test(limit) ? `?limit=${limit}` : "";
  return proxyThreads(request, agent, query);
}
