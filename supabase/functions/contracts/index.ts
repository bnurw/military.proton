// Military Proton — contracts API (Supabase Edge Function).
//
// Thin, typed HTTP layer over the Postgres RPCs. All authority stays in
// Postgres: this function authenticates the Supabase JWT, forwards the
// caller's own token to PostgREST RPCs (so auth.uid() and RLS apply), and
// maps database error prefixes to HTTP status + stable error codes —
// most importantly CONTRACT_LOCKED_NO_WEAKENING -> HTTP 403.
//
// Routes (function name "contracts"):
//   POST /contracts/sign              sign the 90-day contract
//   POST /contracts/tighten           increase-only policy tightening
//   POST /contracts/rules             add one stricter locked rule
//   GET  /contracts/contract          ?contract_id=... (omit = active;
//                                     reinstall-restore payload, projection v2)
//   POST /contracts/anchors/generate  compute + persist daily anchors
//   POST /contracts/anchors/complete  complete today's anchor (server time)
//   POST /contracts/bypass-attempt    report tamper kind (clock/timezone/
//                                     permission/force-stop/reinstall)
//   POST /contracts/metrics           record today's deep-work/gaming mins
//   POST /contracts/streak/evaluate   judge elapsed days, return streak
//   GET  /contracts/scorecard         ?contract_id=... weekly scorecards
//   DELETE /contracts/account         delete own discipline data (FA-10)
// Signed server-time attestation lives in the separate server-time function.
//
// No secrets are hardcoded: SUPABASE_URL / SUPABASE_ANON_KEY /
// SUPABASE_SERVICE_ROLE_KEY are injected by the Supabase runtime into the
// Edge Function environment only — never shipped to clients. The service
// role is used for exactly one thing (BE-01): persisting server-generated
// anchors, after ownership was verified with the caller's own JWT.
// Clients can never call persist_daily_anchors themselves (EXECUTE
// revoked from authenticated in Postgres).
import {
  computeAnchorRange,
  type AnchorConfig,
  type DeepWorkRule,
  type FaithMode,
} from "../_shared/anchors.ts";

const CORS_HEADERS: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "GET, POST, DELETE, OPTIONS",
};

interface ApiError {
  error: { code: string; message: string };
}

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
  });
}

function fail(status: number, code: string, message: string): Response {
  const body: ApiError = { error: { code, message } };
  return json(body, status);
}

/** Map a Postgres/PostgREST error message prefix to HTTP + stable code. */
function mapDbError(message: string): Response {
  const prefix = message.split(":")[0]?.trim() ?? "";
  switch (prefix) {
    case "CONTRACT_LOCKED_NO_WEAKENING":
    case "RATCHET_VIOLATION":
    case "APPEND_ONLY":
      return fail(403, "CONTRACT_LOCKED_NO_WEAKENING", message);
    case "OUTSIDE_ANCHOR_WINDOW":
      return fail(403, "OUTSIDE_ANCHOR_WINDOW", message);
    case "EMAIL_NOT_VERIFIED":
      return fail(403, "EMAIL_NOT_VERIFIED", message);
    case "DELETION_COOLDOWN":
      return fail(403, "DELETION_COOLDOWN", message);
    case "REAUTH_REQUIRED":
      return fail(403, "REAUTH_REQUIRED", message);
    case "PERSIST_FORBIDDEN":
      return fail(403, "PERSIST_FORBIDDEN", message);
    case "ANCHOR_CONFLICT":
      return fail(409, "ANCHOR_CONFLICT", message);
    case "VERSION_CONFLICT":
      return fail(409, "VERSION_CONFLICT", message);
    case "CONTRACT_NOT_FOUND":
      return fail(404, "CONTRACT_NOT_FOUND", message);
    case "UNAUTHENTICATED":
      return fail(401, "UNAUTHENTICATED", message);
    default:
      if (prefix.startsWith("INVALID_") || prefix === "OUTSIDE_CONTRACT") {
        return fail(422, prefix, message);
      }
      if (message.includes("duplicate key") || message.includes("unique")) {
        return fail(409, "ALREADY_EXISTS", message);
      }
      return fail(500, "INTERNAL", "unexpected database error");
  }
}

interface Caller {
  userId: string;
  authHeader: string;
  lastSignInAt: string | null;
}

function env(name: string): string {
  const value = Deno.env.get(name);
  if (!value) throw new Error(`missing env ${name}`);
  return value;
}

/** Verify the Supabase JWT by asking Auth who it belongs to. */
async function authenticate(req: Request): Promise<Caller | Response> {
  const authHeader = req.headers.get("Authorization") ?? "";
  if (!authHeader.toLowerCase().startsWith("bearer ")) {
    return fail(401, "UNAUTHENTICATED", "missing bearer token");
  }
  const res = await fetch(`${env("SUPABASE_URL")}/auth/v1/user`, {
    headers: {
      apikey: env("SUPABASE_ANON_KEY"),
      Authorization: authHeader,
    },
  });
  if (!res.ok) return fail(401, "UNAUTHENTICATED", "invalid or expired token");
  const user = (await res.json()) as {
    id?: string;
    last_sign_in_at?: string | null;
  };
  if (!user.id) return fail(401, "UNAUTHENTICATED", "invalid token");
  return {
    userId: user.id,
    authHeader,
    lastSignInAt: user.last_sign_in_at ?? null,
  };
}

/** Call a Postgres RPC as the caller (RLS + auth.uid() apply). */
async function rpc<T>(
  caller: Caller,
  fn: string,
  args: Record<string, unknown>,
): Promise<T | Response> {
  const res = await fetch(`${env("SUPABASE_URL")}/rest/v1/rpc/${fn}`, {
    method: "POST",
    headers: {
      apikey: env("SUPABASE_ANON_KEY"),
      Authorization: caller.authHeader,
      "Content-Type": "application/json",
    },
    body: JSON.stringify(args),
  });
  const text = await res.text();
  let parsed: unknown = null;
  try {
    parsed = text ? JSON.parse(text) : null;
  } catch {
    parsed = null;
  }
  if (!res.ok) {
    const message = (parsed as { message?: string } | null)?.message ??
      `rpc ${fn} failed (${res.status})`;
    return mapDbError(message);
  }
  return parsed as T;
}

/** BE-01: server-internal RPC as service role (anchor persistence only).
 * Fails loudly if the runtime did not inject the key — never falls back
 * to the caller's token, which Postgres would reject anyway. */
async function serviceRpc<T>(
  fn: string,
  args: Record<string, unknown>,
): Promise<T | Response> {
  const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!key) {
    return fail(500, "SERVER_MISCONFIGURED",
      "SUPABASE_SERVICE_ROLE_KEY is not configured for anchor persistence");
  }
  const res = await fetch(`${env("SUPABASE_URL")}/rest/v1/rpc/${fn}`, {
    method: "POST",
    headers: {
      apikey: key,
      Authorization: `Bearer ${key}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify(args),
  });
  const text = await res.text();
  let parsed: unknown = null;
  try {
    parsed = text ? JSON.parse(text) : null;
  } catch {
    parsed = null;
  }
  if (!res.ok) {
    const message = (parsed as { message?: string } | null)?.message ??
      `rpc ${fn} failed (${res.status})`;
    return mapDbError(message);
  }
  return parsed as T;
}

function isResponse(value: unknown): value is Response {
  return value instanceof Response;
}

async function readJson(req: Request): Promise<Record<string, unknown> | Response> {
  try {
    const body = await req.json();
    if (body === null || typeof body !== "object" || Array.isArray(body)) {
      return fail(400, "INVALID_BODY", "expected a JSON object");
    }
    return body as Record<string, unknown>;
  } catch {
    return fail(400, "INVALID_BODY", "request body is not valid JSON");
  }
}

function requireString(
  body: Record<string, unknown>,
  field: string,
): string | Response {
  const value = body[field];
  if (typeof value !== "string" || value.trim() === "") {
    return fail(400, "INVALID_BODY", `${field} must be a non-empty string`);
  }
  return value;
}

interface ContractView {
  id: string;
  faith_mode: FaithMode;
  timezone: string;
  lat: number;
  lng: number;
  locked_config: {
    islam_method?: "karachi" | "mwl";
    asr_factor?: 1 | 2;
    fasting?: boolean;
    digital_fast?: boolean;
    anchor_offsets?: Record<string, number>;
  };
  locked_rules: Array<{
    rule_type: string;
    target_identifier: string;
    daily_limit_minutes: number | null;
    window_start_anchor: string | null;
    window_end_anchor: string | null;
  }>;
}

async function handleGenerateAnchors(
  caller: Caller,
  body: Record<string, unknown>,
): Promise<Response> {
  const contractId = requireString(body, "contract_id");
  if (isResponse(contractId)) return contractId;
  const from = requireString(body, "from_date_local");
  if (isResponse(from)) return from;
  const to = requireString(body, "to_date_local");
  if (isResponse(to)) return to;
  if (!/^\d{4}-\d{2}-\d{2}$/.test(from) || !/^\d{4}-\d{2}-\d{2}$/.test(to) || from > to) {
    return fail(400, "INVALID_BODY", "from/to_date_local must be YYYY-MM-DD, from <= to");
  }
  const spanDays = (Date.parse(to) - Date.parse(from)) / 86_400_000;
  if (spanDays > 91) {
    return fail(400, "INVALID_BODY", "anchor range may cover at most 92 days");
  }
  const contract = await rpc<ContractView>(caller, "get_contract", {
    p_contract_id: contractId,
  });
  if (isResponse(contract)) return contract;

  const config: AnchorConfig = {
    islamMethod: contract.locked_config.islam_method ?? "karachi",
    asrFactor: contract.locked_config.asr_factor ?? 2,
    fasting: contract.locked_config.fasting ?? false,
    digitalFast: contract.locked_config.digital_fast ?? false,
    anchorOffsetsMinutes: contract.locked_config.anchor_offsets ?? {},
  };
  const deepWorkRules: DeepWorkRule[] = contract.locked_rules
    .filter((r) => r.rule_type === "DEEP_WORK" && r.window_start_anchor && r.window_end_anchor)
    .map((r) => ({
      label: r.target_identifier,
      windowStartAnchor: r.window_start_anchor as string,
      windowEndAnchor: r.window_end_anchor as string,
      dailyLimitMinutes: r.daily_limit_minutes,
    }));

  // Deterministic generation from the locked rule; persistence is
  // idempotent and refuses to move an existing anchor (ANCHOR_CONFLICT).
  const anchors = computeAnchorRange(
    {
      faithMode: contract.faith_mode,
      timezone: contract.timezone,
      lat: contract.lat,
      lng: contract.lng,
      config,
    },
    from,
    to,
    deepWorkRules,
  );
  // Ownership was verified above via get_contract with the caller's JWT;
  // anchors were generated here from the locked contract fields. The
  // client supplied only contract_id + date range (BE-01).
  const persisted = await serviceRpc("persist_daily_anchors", {
    p_contract_id: contractId,
    p_anchors: anchors.map((a) => ({
      date_local: a.dateLocal,
      anchor_name: a.anchorName,
      start_utc: a.startUtc,
      end_utc: a.endUtc,
      seasonal_mode: a.seasonalMode,
      is_required: a.isRequired,
    })),
  });
  if (isResponse(persisted)) return persisted;
  return json({ contract_id: contractId, from, to, ...(persisted as object), anchors });
}

async function handler(req: Request): Promise<Response> {
  if (req.method === "OPTIONS") return new Response(null, { headers: CORS_HEADERS });
  const url = new URL(req.url);
  const route = url.pathname.replace(/^.*\/contracts\/?/, "/").replace(/\/$/, "") || "/";
  const caller = await authenticate(req);
  if (isResponse(caller)) return caller;

  try {
    if (req.method === "GET" && (route === "/contract" || route === "/active")) {
      const contractId = url.searchParams.get("contract_id");
      const deviceId = url.searchParams.get("device_id");
      const result = contractId
        ? await rpc(caller, "get_contract", {
            p_contract_id: contractId,
            p_device_id: deviceId,
          })
        : await rpc(caller, "get_active_contract", { p_device_id: deviceId });
      return isResponse(result) ? result : json(result);
    }
    if (req.method === "GET" && route === "/scorecard") {
      const contractId = url.searchParams.get("contract_id");
      if (!contractId) return fail(400, "INVALID_BODY", "contract_id is required");
      const result = await rpc(caller, "get_weekly_scorecards", {
        p_contract_id: contractId,
      });
      return isResponse(result) ? result : json({ contract_id: contractId, scorecards: result });
    }
    if (req.method === "DELETE" && route === "/account") {
      // FA-10 + P0-5: deletion is immediate and total, but requires a
      // RECENT sign-in (reauth): the RPC cannot verify a password, so
      // the Edge checks auth last_sign_in_at within 10 minutes. A
      // tombstone (hashed email + device + contract end) survives and
      // blocks re-signing until the deleted contract would have ended.
      const lastSignIn = caller.lastSignInAt
        ? Date.parse(caller.lastSignInAt)
        : NaN;
      if (!Number.isFinite(lastSignIn) ||
          Date.now() - lastSignIn > 10 * 60 * 1000) {
        return fail(403, "REAUTH_REQUIRED",
          "sign in again (within 10 minutes) before deleting your account");
      }
      // Deletes the caller's contracts/rules/anchors/logs/events/
      // profile and returns a receipt. The auth record itself is removed
      // via Supabase admin/dashboard (cascade clears any remainder).
      const result = await rpc(caller, "delete_account", {});
      return isResponse(result) ? result : json(result);
    }
    if (req.method !== "POST") {
      return fail(404, "NOT_FOUND", `no route ${req.method} ${route}`);
    }
    const body = await readJson(req);
    if (isResponse(body)) return body;

    switch (route) {
      case "/sign": {
        const result = await rpc(caller, "sign_contract", {
          p_faith_mode: body.faith_mode,
          p_goal: body.goal,
          p_timezone: body.timezone,
          p_lat: body.lat,
          p_lng: body.lng,
          p_policy: body.policy,
          p_locked_config: body.locked_config ?? {},
          p_device_id: body.device_id ?? null,
        });
        return isResponse(result) ? result : json(result, 201);
      }
      case "/tighten": {
        const contractId = requireString(body, "contract_id");
        if (isResponse(contractId)) return contractId;
        const result = await rpc(caller, "tighten_contract", {
          p_contract_id: contractId,
          p_new_policy: body.policy,
          p_expected_version: body.expected_version,
        });
        return isResponse(result) ? result : json(result);
      }
      case "/rules": {
        const contractId = requireString(body, "contract_id");
        if (isResponse(contractId)) return contractId;
        const result = await rpc(caller, "add_locked_rule", {
          p_contract_id: contractId,
          p_rule_type: body.rule_type,
          p_target_identifier: body.target_identifier,
          p_daily_limit_minutes: body.daily_limit_minutes ?? null,
          p_window_start_anchor: body.window_start_anchor ?? null,
          p_window_end_anchor: body.window_end_anchor ?? null,
          p_expected_version: body.expected_version ?? null,
        });
        return isResponse(result) ? result : json(result, 201);
      }
      case "/anchors/generate":
        return await handleGenerateAnchors(caller, body);
      case "/anchors/complete": {
        const contractId = requireString(body, "contract_id");
        if (isResponse(contractId)) return contractId;
        const anchorName = requireString(body, "anchor_name");
        if (isResponse(anchorName)) return anchorName;
        // BE-02: ensure today's server-generated windows exist, then let
        // Postgres enforce [start_utc, end_utc] against the server clock.
        const contract = await rpc<ContractView>(caller, "get_contract", {
          p_contract_id: contractId,
          p_device_id: body.device_id ?? null,
        });
        if (isResponse(contract)) return contract;
        const todayLocal = new Intl.DateTimeFormat("en-CA", {
          timeZone: contract.timezone,
          year: "numeric",
          month: "2-digit",
          day: "2-digit",
        }).format(new Date());
        const generated = await handleGenerateAnchors(caller, {
          contract_id: contractId,
          from_date_local: todayLocal,
          to_date_local: todayLocal,
        });
        if (isResponse(generated) && generated.status !== 200) {
          return generated;
        }
        const result = await rpc(caller, "complete_anchor", {
          p_contract_id: contractId,
          p_anchor_name: anchorName,
        });
        return isResponse(result) ? result : json(result);
      }
      case "/bypass-attempt": {
        const contractId = requireString(body, "contract_id");
        if (isResponse(contractId)) return contractId;
        // Closed tamper-kind enum; 'clock_drift' is the legacy alias.
        const rawKind = body.kind ?? body.reason ?? "clock_tamper";
        const kind = rawKind === "clock_drift" ? "clock_tamper" : rawKind;
        const kinds = [
          "clock_tamper",
          "timezone_change",
          "permission_revoked",
          "force_stop_suspected",
          "reinstall_restore",
        ];
        if (typeof kind !== "string" || !kinds.includes(kind)) {
          return fail(422, "INVALID_BYPASS_KIND", `kind must be one of ${kinds.join(", ")}`);
        }
        const result = await rpc(caller, "log_bypass_attempt", {
          p_contract_id: contractId,
          p_reason: kind,
          p_client_drift_seconds: body.client_drift_seconds ?? null,
        });
        return isResponse(result) ? result : json(result);
      }
      case "/metrics": {
        const contractId = requireString(body, "contract_id");
        if (isResponse(contractId)) return contractId;
        const result = await rpc(caller, "record_daily_metrics", {
          p_contract_id: contractId,
          p_deep_work_minutes: body.deep_work_minutes,
          p_gaming_minutes: body.gaming_minutes,
        });
        return isResponse(result) ? result : json(result);
      }
      case "/streak/evaluate": {
        const contractId = requireString(body, "contract_id");
        if (isResponse(contractId)) return contractId;
        const result = await rpc(caller, "evaluate_streak", {
          p_contract_id: contractId,
        });
        return isResponse(result) ? result : json(result);
      }
      default:
        return fail(404, "NOT_FOUND", `no route POST ${route}`);
    }
  } catch (error) {
    console.error("contracts api error", error);
    return fail(500, "INTERNAL", "unexpected server error");
  }
}

Deno.serve(handler);
