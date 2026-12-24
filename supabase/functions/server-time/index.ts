// Military Proton — signed server-time attestation.
//
// The client must never trust the device wall clock for anchors, block
// windows, or streak days. It calls this function, verifies the HMAC
// signature, and from then on derives "now" as:
//
//   attested_server_time + (device_monotonic_now - device_monotonic_at_fetch)
//
// so changing the device clock afterwards has no effect. The signing secret
// lives only in the function's environment — set it with:
//   supabase secrets set RATCHET90_TIME_ATTESTATION_SECRET=<long-random-value>
// It is never hardcoded, never shipped in the app, and never logged. The app
// verifies signatures against the same secret provisioned at build time via
// --dart-define (see supabase/README.md); treat it as an integrity check
// against casual tampering, with the database RPCs as the final authority —
// every state-changing RPC re-derives time from the server clock anyway.

interface TimeAttestationRequest {
  /** Client-generated random nonce, echoed back inside the signed payload. */
  nonce?: string;
  /** IANA timezone the client wants the local rendering for. */
  timezone_id?: string;
}

interface TimeAttestation {
  server_time_utc: string;
  epoch_ms: number;
  timezone_id: string;
  local_time: string;
  utc_offset_seconds: number;
  nonce: string;
  /** Hex HMAC-SHA256 over the canonical payload (see canonicalPayload). */
  signature: string;
  algorithm: "HMAC-SHA256";
}

const CORS_HEADERS: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
};

function jsonResponse(body: unknown, status: number): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
  });
}

function canonicalPayload(a: Omit<TimeAttestation, "signature" | "algorithm">): string {
  // Fixed field order; the client rebuilds exactly this string to verify.
  return [
    "ratchet90-time-v1",
    a.server_time_utc,
    String(a.epoch_ms),
    a.timezone_id,
    a.local_time,
    String(a.utc_offset_seconds),
    a.nonce,
  ].join("|");
}

async function hmacHex(secret: string, message: string): Promise<string> {
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign(
    "HMAC",
    key,
    new TextEncoder().encode(message),
  );
  return [...new Uint8Array(signature)]
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

function isValidTimezone(timezoneId: string): boolean {
  try {
    Intl.DateTimeFormat("en-US", { timeZone: timezoneId });
    return true;
  } catch {
    return false;
  }
}

Deno.serve(async (req: Request): Promise<Response> => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: CORS_HEADERS });
  }
  if (req.method !== "GET" && req.method !== "POST") {
    return jsonResponse({ error: "METHOD_NOT_ALLOWED" }, 405);
  }

  const secret = Deno.env.get("RATCHET90_TIME_ATTESTATION_SECRET");
  if (!secret || secret.length < 32) {
    // Fail closed: an unsigned or weakly-signed attestation is worse than none.
    console.error("RATCHET90_TIME_ATTESTATION_SECRET missing or too short");
    return jsonResponse({ error: "SERVER_NOT_CONFIGURED" }, 500);
  }

  let request: TimeAttestationRequest = {};
  if (req.method === "POST") {
    try {
      request = (await req.json()) as TimeAttestationRequest;
    } catch {
      return jsonResponse({ error: "INVALID_JSON" }, 400);
    }
  } else {
    const url = new URL(req.url);
    request = {
      nonce: url.searchParams.get("nonce") ?? undefined,
      timezone_id: url.searchParams.get("timezone_id") ?? undefined,
    };
  }

  const nonce = request.nonce ?? "";
  if (nonce.length > 128) {
    return jsonResponse({ error: "NONCE_TOO_LONG" }, 400);
  }
  const timezoneId = request.timezone_id ?? "UTC";
  if (!isValidTimezone(timezoneId)) {
    return jsonResponse({ error: "INVALID_TIMEZONE" }, 400);
  }

  const now = new Date();
  const epochMs = now.getTime();

  // Local rendering + offset via Intl (no external dependency).
  const parts = new Intl.DateTimeFormat("en-CA", {
    timeZone: timezoneId,
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit",
    hour12: false,
  }).formatToParts(now);
  const part = (type: string): string =>
    parts.find((p) => p.type === type)?.value ?? "00";
  const hour = part("hour") === "24" ? "00" : part("hour");
  const localTime =
    `${part("year")}-${part("month")}-${part("day")}T${hour}:${part("minute")}:${part("second")}`;

  const asUtc = Date.UTC(
    Number(part("year")),
    Number(part("month")) - 1,
    Number(part("day")),
    Number(hour),
    Number(part("minute")),
    Number(part("second")),
  );
  const utcOffsetSeconds = Math.round((asUtc - epochMs) / 1000);

  const unsigned: Omit<TimeAttestation, "signature" | "algorithm"> = {
    server_time_utc: now.toISOString(),
    epoch_ms: epochMs,
    timezone_id: timezoneId,
    local_time: localTime,
    utc_offset_seconds: utcOffsetSeconds,
    nonce,
  };

  const attestation: TimeAttestation = {
    ...unsigned,
    signature: await hmacHex(secret, canonicalPayload(unsigned)),
    algorithm: "HMAC-SHA256",
  };

  return jsonResponse(attestation, 200);
});
