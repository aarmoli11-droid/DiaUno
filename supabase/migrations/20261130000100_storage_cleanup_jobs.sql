-- Limpieza física de Storage.
--
-- Contexto: al borrar una tarea/ocurrencia/transacción/proyecto, las filas de
-- `public.files` desaparecen por ON DELETE CASCADE, pero los objetos del bucket
-- quedan huérfanos. El cliente no debe recibir service_role ni borrar rutas
-- ajenas por prefijo.
--
-- Solución: cola transaccional + worker server-side (Edge Function).
--   * El trigger BEFORE DELETE encola la ruta exacta en la misma transacción.
--     Si el borrado hace rollback, el trabajo también desaparece.
--   * El worker usa service_role fuera del cliente, reclama trabajos con
--     FOR UPDATE SKIP LOCKED y sólo borra la ruta exacta.
--   * `avatars` queda fuera del flujo automático.

create table if not exists public.storage_cleanup_jobs (
  id uuid primary key default gen_random_uuid(),
  bucket text not null
    check (bucket in ('task-evidence', 'finance-receipts')),
  object_path text not null
    check (
      char_length(object_path) between 1 and 1024
      and object_path !~ '^/'
      and object_path !~ '(^|/)\.\.(/|$)'
    ),
  file_id uuid,
  reason text not null default 'file_row_deleted'
    check (char_length(reason) between 1 and 120),
  status text not null default 'pending'
    check (status in ('pending', 'processing', 'done', 'failed', 'skipped')),
  attempts integer not null default 0
    check (attempts >= 0),
  last_attempt_at timestamptz,
  last_error text,
  next_attempt_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  finished_at timestamptz,
  unique (bucket, object_path)
);

create index if not exists storage_cleanup_jobs_due_idx
  on public.storage_cleanup_jobs (next_attempt_at, created_at)
  where status in ('pending', 'processing');

-- Sin políticas: anon y authenticated no pueden leer ni escribir la cola.
-- service_role (worker) omite RLS y recibe sólo los privilegios que necesita.
alter table public.storage_cleanup_jobs enable row level security;
revoke all on table public.storage_cleanup_jobs
  from public, anon, authenticated;
grant select on table public.storage_cleanup_jobs to service_role;

-- El worker comprueba referencias restantes en `files`.
grant select on table public.files to service_role;

-- ---------------------------------------------------------------------------
-- Trigger: encola la ruta exacta al desaparecer la fila de metadatos.
-- Es SECURITY DEFINER para poder escribir en la cola aunque el cliente no
-- tenga privilegios sobre ella. Corre en la misma transacción que el DELETE.
-- ---------------------------------------------------------------------------
create or replace function public.enqueue_storage_cleanup_job()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  -- Los avatares no se borran automáticamente: su ciclo de vida es distinto.
  if old.bucket not in ('task-evidence', 'finance-receipts') then
    return old;
  end if;

  insert into public.storage_cleanup_jobs (bucket, object_path, file_id, reason)
  values (old.bucket, old.storage_path, old.id, 'file_row_deleted')
  on conflict (bucket, object_path) do update
    set file_id = excluded.file_id,
        -- Si otra fila borrada vuelve a apuntar a la misma ruta (no hay UNIQUE
        -- en files.storage_path), el trabajo vuelve a estar pendiente aunque un
        -- worker lo estuviera procesando. Así el objeto no queda huérfano si
        -- el worker lo había omitido por "still_referenced".
        status = 'pending',
        attempts = case
          when public.storage_cleanup_jobs.status in ('pending', 'processing')
            then public.storage_cleanup_jobs.attempts
          else 0
        end,
        next_attempt_at = now(),
        last_error = null,
        finished_at = null,
        updated_at = now();

  return old;
end;
$$;

drop trigger if exists files_enqueue_storage_cleanup on public.files;
create trigger files_enqueue_storage_cleanup
  before delete on public.files
  for each row execute function public.enqueue_storage_cleanup_job();

-- ---------------------------------------------------------------------------
-- Reclamo transaccional de trabajos.
-- FOR UPDATE SKIP LOCKED evita que dos workers procesen el mismo trabajo.
-- También recupera trabajos 'processing' abandonados por un worker caído.
-- ---------------------------------------------------------------------------
create or replace function public.claim_storage_cleanup_jobs(
  p_limit integer default 10
)
returns setof public.storage_cleanup_jobs
language sql
security definer
set search_path = public
as $$
  with due as (
    select id
      from public.storage_cleanup_jobs
     where (
             status = 'pending'
             and next_attempt_at <= now()
           )
        or (
             status = 'processing'
             and last_attempt_at < now() - interval '15 minutes'
           )
     order by next_attempt_at, created_at
     for update skip locked
     limit greatest(1, least(coalesce(p_limit, 10), 50))
  )
  update public.storage_cleanup_jobs j
     set status = 'processing',
         attempts = j.attempts + 1,
         last_attempt_at = now(),
         updated_at = now()
    from due
   where j.id = due.id
  returning j.*;
$$;

-- ---------------------------------------------------------------------------
-- Cierre de un trabajo. Valida el estado y trunca el error para no guardar
-- mensajes largos ni secretos.
-- ---------------------------------------------------------------------------
create or replace function public.finish_storage_cleanup_job(
  p_id uuid,
  p_status text,
  p_error text default null,
  p_next_attempt_at timestamptz default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if p_status not in ('pending', 'done', 'failed', 'skipped') then
    raise exception 'Estado de limpieza no válido: %', p_status
      using errcode = '22023';
  end if;

  update public.storage_cleanup_jobs
     set status = p_status,
         last_error = case
           when p_status = 'done' then null
           else left(coalesce(p_error, ''), 500)
         end,
         next_attempt_at = case
           when p_status = 'pending' then coalesce(p_next_attempt_at, now())
           else now()
         end,
         finished_at = case
           when p_status in ('done', 'failed', 'skipped') then now()
           else null
         end,
         updated_at = now()
   where id = p_id
     and status = 'processing';

  if not found then
    -- El trabajo pudo reencolarse (otra fila borrada) o cerrarse por un worker
    -- anterior. No se sobrescribe un estado más reciente.
    raise exception 'Trabajo no reclamado o ya cerrado: %', p_id
      using errcode = 'P0002';
  end if;
end;
$$;

-- Sólo el worker (service_role) puede reclamar o cerrar trabajos.
revoke all on function public.claim_storage_cleanup_jobs(integer)
  from public, anon, authenticated;
revoke all on function public.finish_storage_cleanup_job(uuid, text, text, timestamptz)
  from public, anon, authenticated;
grant execute on function public.claim_storage_cleanup_jobs(integer)
  to service_role;
grant execute on function public.finish_storage_cleanup_job(uuid, text, text, timestamptz)
  to service_role;
