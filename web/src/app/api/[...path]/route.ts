import type { NextRequest } from "next/server";

const REQUEST_HEADERS = ["content-type", "accept", "x-user-id", "x-request-id"];
const RESPONSE_HEADERS = [
  "content-type",
  "location",
  "retry-after",
  "x-request-id",
  "x-db-node",
];

async function forward(
  req: NextRequest,
  ctx: RouteContext<"/api/[...path]">,
): Promise<Response> {
  const base = (process.env.API_URL ?? "http://localhost:8080").replace(
    /\/+$/,
    "",
  );
  const { path } = await ctx.params;
  const target = `${base}/${path.map(encodeURIComponent).join("/")}${req.nextUrl.search}`;

  const headers = new Headers();
  for (const h of REQUEST_HEADERS) {
    const v = req.headers.get(h);
    if (v) headers.set(h, v);
  }

  let res: Response;
  try {
    res = await fetch(target, {
      method: req.method,
      headers,
      body:
        req.method === "GET" || req.method === "HEAD"
          ? undefined
          : await req.arrayBuffer(),
      cache: "no-store",
      redirect: "manual",
      signal: AbortSignal.timeout(15_000),
    });
  } catch {
    return Response.json(
      {
        error: {
          code: "api_unreachable",
          message: `Chat API unreachable at ${base}`,
        },
      },
      { status: 502 },
    );
  }

  const out = new Headers({ "cache-control": "no-store" });
  for (const h of RESPONSE_HEADERS) {
    const v = res.headers.get(h);
    if (v) out.set(h, v);
  }
  return new Response(res.body, { status: res.status, headers: out });
}

export { forward as GET, forward as POST, forward as PUT, forward as DELETE };
