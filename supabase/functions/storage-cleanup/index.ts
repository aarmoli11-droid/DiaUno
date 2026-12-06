// Worker de limpieza física de Storage.
//
// Lo invoca pg_cron -> pg_net -> esta función con la service_role key guardada
// en Vault. También puede invocarse manualmente con la misma clave.
//
// Principios de seguridad:
//   * La service_role key NUNCA se expone al cliente Flutter ni se registra.
//   * Sólo se borra la ruta exacta encolada por el trigger de `public.files`.
//   * Nunca se listan prefijos ni se borran carpetas completas.
//   * El bucket `avatars` queda fuera: la cola sólo admite
//     `task-evidence` y `finance-receipts`.
//   * Si otra fila de `files` sigue apuntando al mismo objeto, no se borra.
//   * Un 404 significa que el objeto ya no existe: el trabajo es exitoso.
//
// Variables de entorno:
//   SUPABASE_URL                    (inyectada por Supabase)
//   STORAGE_CLEANUP_TOKEN           (secreto dedicado; JWT legacy service_role)
//   SUPABASE_SERVICE_ROLE_KEY       (respaldo si falta el secreto dedicado)
//
// Nota: en proyectos nuevos SUPABASE_SERVICE_ROLE_KEY es una clave opaca
// `sb_secret_*`, no un JWT con claim `role`; por eso la autenticacion se basa
// en la comparacion de tiempo constante del token exacto, no en decodificar
// el JWT.

import { createClient } from "npm:@supabase/supabase-js@2";

const ALLOWED_BUCKETS = new Set(["task-evidence", "finance-receipts"]);
const MAX_ATTEMPTS = 8;
const MAX_JOBS_PER_RUN = 25;

type CleanupJob = {
  id: string;
  bucket: string;
  object_path: string;
  attempts: number;
};

type Outcome = "done" | "retry" | "failed" | "skipped";

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

function constantTimeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

function bearerToken(req: Request): string {
  const header = req.headers.get("Authorization") ?? "";
  const match = /^Bearer\s+(.+)$/i.exec(header.trim());
  return match ? match[1] : "";
}

function isValidObjectPath(path: string): boolean {
  if (!path || path.length > 1024) return false;
  if (path.startsWith("/") || path.endsWith("/")) return false;
  if (path.includes("\\") || path.includes("\0")) return false;
  if (/[*?\[\]{}]/.test(path)) return false;
  return !path.split("/").some((segment) => segment === "" || segment === "." || segment === "..");
}

function isNotFoundError(error: { message?: string; statusCode?: string | number } | null): boolean {
  if (!error) return false;
  const code = String(error.statusCode ?? "");
  const message = (error.message ?? "").toLowerCase();
  if (code === "404") return true;
  return (
    message.includes("not found") ||
    message.includes("does not exist") ||
    message.includes("no such object")
  );
}

function isRetryableError(error: { message?: string; statusCode?: string | number } | null): boolean {
  if (!error) return false;
  const code = Number(error.statusCode ?? NaN);
  if (code === 408 || code === 425 || code === 429 || code >= 500) return true;
  const message = (error.message ?? "").toLowerCase();
  return (
    message.includes("timeout") ||
    message.includes("timed out") ||
    message.includes("network") ||
    message.includes("connection") ||
    message.includes("fetch failed") ||
    message.includes("econnreset") ||
    message.includes("temporarily")
  );
}

function backoffSeconds(attempts: number): number {
  const base = Math.min(30 * 2 ** Math.max(0, attempts - 1), 6 * 60 * 60);
  // Jitter determinista para no sincronizar reintentos entre trabajos.
  return base + (attempts % 7) * 5;
}

Deno.serve(async (req: Request): Promise<Response> => {
  if (req.method !== "POST") {
    return json({ error: "method_not_allowed" }, 405);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
  const serviceKey = Deno.env.get("STORAGE_CLEANUP_TOKEN") ??
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  if (!supabaseUrl || !serviceKey) {
    console.error("storage-cleanup: faltan SUPABASE_URL/STORAGE_CLEANUP_TOKEN");
    return json({ error: "worker_not_configured" }, 500);
  }

  const token = bearerToken(req);
  if (!token || !constantTimeEqual(token, serviceKey)) {
    return json({ error: "unauthorized" }, 401);
  }

  const admin = createClient(supabaseUrl, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const { data: claimed, error: claimError } = await admin.rpc(
    "claim_storage_cleanup_jobs",
    { p_limit: MAX_JOBS_PER_RUN },
  );

  if (claimError) {
    console.error("storage-cleanup: no se pudieron reclamar trabajos", claimError.message);
    return json({ error: "claim_failed" }, 500);
  }

  const jobs = (claimed ?? []) as CleanupJob[];
  const summary = { claimed: jobs.length, done: 0, retry: 0, failed: 0, skipped: 0 };

  const finish = async (
    job: CleanupJob,
    outcome: Outcome,
    reason?: string,
    delaySeconds?: number,
  ) => {
    const nextAttempt = outcome === "retry"
      ? new Date(Date.now() + (delaySeconds ?? backoffSeconds(job.attempts)) * 1000).toISOString()
      : null;

    const { error } = await admin.rpc("finish_storage_cleanup_job", {
      p_id: job.id,
      p_status: outcome === "retry" ? "pending" : outcome,
      p_error: reason ?? null,
      p_next_attempt_at: nextAttempt,
    });

    if (error) {
      console.error(
        `storage-cleanup: no se pudo cerrar el trabajo ${job.id} (${outcome})`,
        error.message,
      );
      return;
    }
    summary[outcome] += 1;
  };

  for (const job of jobs) {
    try {
      if (!ALLOWED_BUCKETS.has(job.bucket)) {
        await finish(job, "skipped", "unsupported_bucket");
        continue;
      }
      if (!isValidObjectPath(job.object_path)) {
        await finish(job, "failed", "invalid_object_path");
        continue;
      }

      // Otra fila de `files` puede referenciar la misma ruta (no hay UNIQUE).
      // En ese caso no se borra: el objeto sigue en uso.
      const { data: stillReferenced, error: refError } = await admin
        .from("files")
        .select("id")
        .eq("bucket", job.bucket)
        .eq("storage_path", job.object_path)
        .limit(1);

      if (refError) {
        const outcome: Outcome = isRetryableError(refError) && job.attempts < MAX_ATTEMPTS
          ? "retry"
          : "failed";
        await finish(job, outcome, `reference_check_failed: ${refError.message}`);
        continue;
      }
      if (stillReferenced && stillReferenced.length > 0) {
        // Se reencola si esa otra fila se borra más adelante (el trigger lo hace).
        await finish(job, "skipped", "still_referenced");
        continue;
      }

      // Borrado de la ruta exacta. remove() no acepta comodines ni prefijos.
      const { data: removed, error: removeError } = await admin.storage
        .from(job.bucket)
        .remove([job.object_path]);

      if (removeError) {
        if (isNotFoundError(removeError)) {
          await finish(job, "done", undefined);
        } else if (isRetryableError(removeError) && job.attempts < MAX_ATTEMPTS) {
          await finish(job, "retry", `storage_error: ${removeError.message}`);
        } else {
          await finish(job, "failed", `storage_error: ${removeError.message}`);
        }
        continue;
      }

      // Sin error y sin elementos: el objeto ya no existía (idempotente).
      const removedCount = Array.isArray(removed) ? removed.length : 0;
      await finish(job, "done", removedCount === 0 ? "already_absent" : undefined);
    } catch (error) {
      const message = error instanceof Error ? error.message : "unexpected_error";
      if (job.attempts < MAX_ATTEMPTS) {
        await finish(job, "retry", `unexpected: ${message}`);
      } else {
        await finish(job, "failed", `unexpected: ${message}`);
      }
    }
  }

  console.log(
    `storage-cleanup: claimed=${summary.claimed} done=${summary.done} ` +
      `retry=${summary.retry} failed=${summary.failed} skipped=${summary.skipped}`,
  );
  return json(summary);
});
