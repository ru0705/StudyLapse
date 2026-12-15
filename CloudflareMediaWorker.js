// Deploy as the `studylapse-media` Worker with an R2 binding named MEDIA_BUCKET
// and the MEDIA_SIGNING_KEY, TURN_KEY_ID, and TURN_KEY_API_TOKEN secrets.
const SUPABASE_URL = "https://scshblchdndqwgbdauwn.supabase.co";
const SUPABASE_PUBLISHABLE_KEY = "sb_publishable_QNJvgn86W_1Jfb08lFzCJQ_WtrIHXFd";

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (request.method === "OPTIONS") return new Response(null, { headers: corsHeaders() });
    if (url.pathname === "/health" && request.method === "GET") {
      return jsonResponse({ ok: true, service: "StudyLapse media" });
    }

    try {
      if (url.pathname === "/turn-credentials" && request.method === "GET") {
        const user = await authenticatedUser(request);
        if (!user) return errorResponse(401, "unauthorized");
        if (!env.TURN_KEY_ID || !env.TURN_KEY_API_TOKEN) return errorResponse(503, "turn_unavailable");

        const response = await fetch(
          `https://rtc.live.cloudflare.com/v1/turn/keys/${encodeURIComponent(env.TURN_KEY_ID)}/credentials/generate-ice-servers`,
          {
            method: "POST",
            headers: {
              authorization: `Bearer ${env.TURN_KEY_API_TOKEN}`,
              "content-type": "application/json",
            },
            body: JSON.stringify({
              ttl: 3600,
              customIdentifier: `user-${String(user.id).replaceAll("-", "").slice(0, 26)}`,
            }),
          },
        );
        if (!response.ok) {
          console.error("turn_credentials_error", response.status);
          return errorResponse(502, "turn_unavailable");
        }
        return jsonResponse(await response.json());
      }

      if (url.pathname === "/upload" && request.method === "PUT") {
        const user = await authenticatedUser(request);
        const key = safeKey(url.searchParams.get("path"));
        const contentLength = request.headers.get("content-length");
        if (!contentLength || !/^\d+$/.test(contentLength) || Number(contentLength) <= 0) {
          return errorResponse(411, "content_length_required");
        }
        if (!user || !key || key.split("/")[0].toLowerCase() !== String(user.id).toLowerCase()) return errorResponse(403, "forbidden");
        const row = await visibleSession(request, key);
        if (!row || row.user_id !== user.id) return errorResponse(403, "forbidden");
        await env.MEDIA_BUCKET.put(key, request.body, {
          httpMetadata: { contentType: request.headers.get("content-type") || "video/quicktime" },
        });
        return jsonResponse({ success: true });
      }

      if (url.pathname === "/signed" && request.method === "GET") {
        const key = safeKey(url.searchParams.get("path"));
        if (!key || !(await authenticatedUser(request))) return errorResponse(401, "unauthorized");
        const row = await visibleSession(request, key);
        if (!row || row.video_path !== `r2:${key}`) return errorResponse(404, "not_found");
        if (!hasSigningKey(env.MEDIA_SIGNING_KEY)) return errorResponse(503, "media_unavailable");
        const expires = Math.floor(Date.now() / 1000) + 1800;
        const signature = await sign(env.MEDIA_SIGNING_KEY, `${key}\n${expires}`);
        const mediaURL = new URL("/media", url.origin);
        mediaURL.searchParams.set("path", key);
        mediaURL.searchParams.set("expires", String(expires));
        mediaURL.searchParams.set("signature", signature);
        return jsonResponse({ url: mediaURL.toString() });
      }

      if (url.pathname === "/media" && request.method === "GET") {
        const key = safeKey(url.searchParams.get("path"));
        const expires = Number(url.searchParams.get("expires"));
        const signature = url.searchParams.get("signature") || "";
        if (!key || !Number.isSafeInteger(expires) || expires < Date.now() / 1000 || expires > Date.now() / 1000 + 1860) {
          return errorResponse(403, "expired");
        }
        if (!hasSigningKey(env.MEDIA_SIGNING_KEY)) return errorResponse(503, "media_unavailable");
        if (!(await verify(env.MEDIA_SIGNING_KEY, `${key}\n${expires}`, signature))) {
          return errorResponse(403, "invalid_signature");
        }
        const hasRange = request.headers.has("range");
        const object = await env.MEDIA_BUCKET.get(key, hasRange ? { range: request.headers } : undefined);
        if (!object) return errorResponse(404, "not_found");
        if (hasRange && !object.range) return errorResponse(416, "range_not_satisfiable");
        const headers = new Headers();
        object.writeHttpMetadata(headers);
        headers.set("etag", object.httpEtag);
        headers.set("accept-ranges", "bytes");
        headers.set("cache-control", "private, max-age=300");
        if (object.range) {
          headers.set("content-range", `bytes ${object.range.offset}-${object.range.end ?? object.range.offset + object.range.length - 1}/${object.size}`);
          headers.set("content-length", String(object.range.length));
        } else {
          headers.set("content-length", String(object.size));
        }
        return new Response(object.body, { status: hasRange ? 206 : 200, headers: withCors(headers) });
      }

      if (url.pathname === "/delete" && request.method === "DELETE") {
        const user = await authenticatedUser(request);
        const key = safeKey(url.searchParams.get("path"));
        if (!user || !key || key.split("/")[0].toLowerCase() !== String(user.id).toLowerCase()) return errorResponse(403, "forbidden");
        const row = await visibleSession(request, key);
        if (!row || row.user_id !== user.id || row.video_path !== `r2:${key}`) return errorResponse(404, "not_found");
        await env.MEDIA_BUCKET.delete(key);
        return jsonResponse({ success: true });
      }

      return errorResponse(404, "not_found");
    } catch (error) {
      console.error("media_error", error);
      return errorResponse(502, "media_error");
    }
  },
};

async function authenticatedUser(request) {
  const token = request.headers.get("authorization")?.replace(/^Bearer\s+/i, "");
  if (!token) return null;
  const response = await fetch(`${SUPABASE_URL}/auth/v1/user`, {
    headers: { apikey: SUPABASE_PUBLISHABLE_KEY, authorization: `Bearer ${token}` },
  });
  if (!response.ok) return null;
  return response.json();
}

async function visibleSession(request, key) {
  const pieces = key.split("/");
  if (pieces.length !== 3 || pieces[2] !== "timelapse.mov") return null;
  const token = request.headers.get("authorization")?.replace(/^Bearer\s+/i, "");
  if (!token) return null;
  const query = new URLSearchParams({ id: `eq.${pieces[1]}`, select: "id,user_id,video_path" });
  const response = await fetch(`${SUPABASE_URL}/rest/v1/study_sessions?${query}`, {
    headers: { apikey: SUPABASE_PUBLISHABLE_KEY, authorization: `Bearer ${token}` },
  });
  if (!response.ok) return null;
  const rows = await response.json();
  return rows.find((item) => String(item.user_id).toLowerCase() === pieces[0].toLowerCase()) || null;
}

function safeKey(value) {
  if (!value || value.length > 240 || value.startsWith("/") || value.includes("..") || value.includes("\\")) return null;
  return /^[0-9a-f-]{36}\/[0-9a-f-]{36}\/timelapse\.mov$/i.test(value) ? value.toLowerCase() : null;
}

async function sign(secret, value) {
  if (!hasSigningKey(secret)) throw new Error("media signing key unavailable");
  const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const bytes = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(value));
  return toBase64URL(new Uint8Array(bytes));
}

function hasSigningKey(secret) {
  return typeof secret === "string" && secret.length >= 32;
}

async function verify(secret, value, signature) {
  const expected = await sign(secret, value);
  return constantTimeEqual(expected, signature);
}

function toBase64URL(bytes) {
  let binary = "";
  bytes.forEach((byte) => { binary += String.fromCharCode(byte); });
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
}

function constantTimeEqual(left, right) {
  if (left.length !== right.length) return false;
  let result = 0;
  for (let index = 0; index < left.length; index += 1) result |= left.charCodeAt(index) ^ right.charCodeAt(index);
  return result === 0;
}

function corsHeaders() {
  return { "access-control-allow-origin": "*", "access-control-allow-methods": "GET,PUT,DELETE,OPTIONS", "access-control-allow-headers": "authorization,content-type,range", "access-control-expose-headers": "content-range,content-length,accept-ranges,etag" };
}

function withCors(headers) {
  const result = new Headers(headers);
  Object.entries(corsHeaders()).forEach(([name, value]) => result.set(name, value));
  return result;
}

function jsonResponse(value) {
  return new Response(JSON.stringify(value), { headers: withCors({ "content-type": "application/json; charset=utf-8", "cache-control": "no-store" }) });
}

function errorResponse(status, message) {
  return new Response(JSON.stringify({ error: message }), { status, headers: withCors({ "content-type": "application/json; charset=utf-8", "cache-control": "no-store" }) });
}
