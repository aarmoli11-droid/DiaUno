-- Pruebas de la cola de limpieza física de Storage (transacción con ROLLBACK).
-- Ejecutar con:
--   docker exec -i supabase_db_D_aUno psql -U postgres -d postgres \
--     -v ON_ERROR_STOP=1 -f - < supabase/tests/storage_cleanup_test.sql
--
-- Cubre el trigger BEFORE DELETE de `files`, las cascadas, la idempotencia por
-- ruta y el contrato de claim/finish del worker. No borra objetos reales de
-- Storage: eso se prueba con objetos sintéticos contra el Edge Runtime.

begin;

insert into auth.users (id, email, encrypted_password, created_at, updated_at)
values ('b1111111-1111-4111-8111-111111111111',
        'cleanup_owner@example.invalid', '', now(), now());

insert into public.projects (id, owner_id, name, created_by, updated_by)
values ('b2222222-2222-4222-8222-222222222222',
        'b1111111-1111-4111-8111-111111111111', 'Proyecto limpieza',
        'b1111111-1111-4111-8111-111111111111',
        'b1111111-1111-4111-8111-111111111111');

insert into public.tasks (id, project_id, created_by, title, start_date, priority)
values ('b3333333-3333-4333-8333-333333333333',
        'b2222222-2222-4222-8222-222222222222',
        'b1111111-1111-4111-8111-111111111111',
        'Tarea con evidencia', '2026-06-01', 'medium');

-- ---------------------------------------------------------------------------
-- 1. Borrar la ocurrencia encola la ruta exacta de su evidencia.
-- ---------------------------------------------------------------------------
do $$
declare
  v_occ uuid;
  v_job public.storage_cleanup_jobs;
begin
  select id into v_occ from public.task_occurrences
   where task_id = 'b3333333-3333-4333-8333-333333333333';

  insert into public.files
    (id, owner_id, project_id, occurrence_id, bucket, storage_path,
     file_name, uploaded_by)
  values ('b4444444-4444-4444-8444-444444444444',
          'b1111111-1111-4111-8111-111111111111',
          'b2222222-2222-4222-8222-222222222222', v_occ,
          'task-evidence', 'b1111111/tasks/evidencia.pdf',
          'evidencia.pdf', 'b1111111-1111-4111-8111-111111111111');

  delete from public.task_occurrences where id = v_occ;

  if exists (select 1 from public.files where id = 'b4444444-4444-4444-8444-444444444444') then
    raise exception 'Limpieza: la cascada no borró la fila de files';
  end if;

  select * into v_job from public.storage_cleanup_jobs
   where bucket = 'task-evidence'
     and object_path = 'b1111111/tasks/evidencia.pdf';
  if not found then
    raise exception 'Limpieza: el borrado no encoló la evidencia';
  end if;
  if v_job.status <> 'pending' or v_job.attempts <> 0 then
    raise exception 'Limpieza: estado inicial inesperado (%, %)', v_job.status, v_job.attempts;
  end if;
  if v_job.file_id is distinct from 'b4444444-4444-4444-8444-444444444444'::uuid then
    raise exception 'Limpieza: file_id no corresponde a la fila borrada';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 2. Dos filas pueden compartir ruta (files.storage_path no es UNIQUE).
--    Un nuevo borrado reencola aunque el worker esté procesando.
-- ---------------------------------------------------------------------------
do $$
declare
  v_job public.storage_cleanup_jobs;
  v_claimed integer;
begin
  insert into public.files
    (id, owner_id, project_id, bucket, storage_path, file_name, uploaded_by)
  values ('b5555555-5555-4555-8555-555555555555',
          'b1111111-1111-4111-8111-111111111111',
          'b2222222-2222-4222-8222-222222222222',
          'task-evidence', 'b1111111/tasks/evidencia.pdf',
          'evidencia.pdf', 'b1111111-1111-4111-8111-111111111111');
  delete from public.files where id = 'b5555555-5555-4555-8555-555555555555';

  select count(*) into v_claimed
    from public.storage_cleanup_jobs
   where bucket = 'task-evidence'
     and object_path = 'b1111111/tasks/evidencia.pdf';
  if v_claimed <> 1 then
    raise exception 'Limpieza: la ruta duplicada generó % trabajos', v_claimed;
  end if;

  -- El worker reclama el trabajo.
  select count(*) into v_claimed
    from public.claim_storage_cleanup_jobs(10) c
   where c.object_path = 'b1111111/tasks/evidencia.pdf';
  if v_claimed <> 1 then
    raise exception 'Limpieza: el claim no devolvió el trabajo pendiente';
  end if;

  -- Un tercer borrado de la misma ruta lo devuelve a pendiente.
  insert into public.files
    (id, owner_id, project_id, bucket, storage_path, file_name, uploaded_by)
  values ('b9999999-9999-4999-8999-999999999999',
          'b1111111-1111-4111-8111-111111111111',
          'b2222222-2222-4222-8222-222222222222',
          'task-evidence', 'b1111111/tasks/evidencia.pdf',
          'evidencia.pdf', 'b1111111-1111-4111-8111-111111111111');
  delete from public.files where id = 'b9999999-9999-4999-8999-999999999999';

  select * into v_job from public.storage_cleanup_jobs
   where bucket = 'task-evidence'
     and object_path = 'b1111111/tasks/evidencia.pdf';
  if v_job.status <> 'pending' then
    raise exception 'Limpieza: el reencolado no devolvió a pending (%)', v_job.status;
  end if;
  if v_job.attempts <> 1 then
    raise exception 'Limpieza: el reencolado reinició los intentos (%)', v_job.attempts;
  end if;
  if v_job.finished_at is not null or v_job.last_error is not null then
    raise exception 'Limpieza: el reencolado no limpió el cierre anterior';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 3. Claim/finish: un trabajo sólo se cierra si está en 'processing'.
-- ---------------------------------------------------------------------------
do $$
declare
  v_job public.storage_cleanup_jobs;
  v_ok boolean;
begin
  -- Evidencia: se reclama de nuevo y se cierra como done.
  select c.* into v_job from public.claim_storage_cleanup_jobs(10) c
   where c.bucket = 'task-evidence'
     and c.object_path = 'b1111111/tasks/evidencia.pdf';
  if not found then
    raise exception 'Limpieza: el trabajo reencolado no se pudo reclamar';
  end if;
  if v_job.status <> 'processing' or v_job.attempts <> 2 then
    raise exception 'Limpieza: estado inesperado tras reclamar (%, %)',
      v_job.status, v_job.attempts;
  end if;
  perform public.finish_storage_cleanup_job(v_job.id, 'done', null, null);

  select * into v_job from public.storage_cleanup_jobs where id = v_job.id;
  if v_job.status <> 'done' or v_job.finished_at is null or v_job.last_error is not null then
    raise exception 'Limpieza: el cierre done no se aplicó';
  end if;

  -- Cerrar dos veces debe fallar: ya no está en processing.
  v_ok := false;
  begin
    perform public.finish_storage_cleanup_job(v_job.id, 'done', null, null);
  exception when others then v_ok := true;
  end;
  if not v_ok then
    raise exception 'Limpieza: se pudo cerrar dos veces el mismo trabajo';
  end if;

  -- Reintento programado: pending con next_attempt_at futuro.
  insert into public.files
    (id, owner_id, project_id, bucket, storage_path, file_name, uploaded_by)
  values ('bddddddd-dddd-4ddd-8ddd-dddddddddddd',
          'b1111111-1111-4111-8111-111111111111',
          'b2222222-2222-4222-8222-222222222222',
          'task-evidence', 'b1111111/tasks/reintento.pdf',
          'reintento.pdf', 'b1111111-1111-4111-8111-111111111111');
  delete from public.files where id = 'bddddddd-dddd-4ddd-8ddd-dddddddddddd';

  select c.* into v_job from public.claim_storage_cleanup_jobs(10) c
   where c.object_path = 'b1111111/tasks/reintento.pdf';
  if not found then
    raise exception 'Limpieza: el trabajo de reintento no se reclamó';
  end if;
  if v_job.attempts <> 1 then
    raise exception 'Limpieza: el claim no incrementó attempts (%)', v_job.attempts;
  end if;

  perform public.finish_storage_cleanup_job(
    v_job.id, 'pending', 'timeout', now() + interval '10 minutes');

  select * into v_job from public.storage_cleanup_jobs where id = v_job.id;
  if v_job.status <> 'pending'
     or v_job.next_attempt_at <= now()
     or v_job.finished_at is not null
     or v_job.last_error <> 'timeout' then
    raise exception 'Limpieza: el reintento no programó next_attempt_at';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 4. `avatars` nunca se encola.
-- ---------------------------------------------------------------------------
do $$
declare
  v_before integer;
  v_after integer;
begin
  select count(*) into v_before from public.storage_cleanup_jobs;

  insert into public.files
    (id, owner_id, bucket, storage_path, file_name, uploaded_by)
  values ('b6666666-6666-4666-8666-666666666666',
          'b1111111-1111-4111-8111-111111111111',
          'avatars', 'b1111111/avatar.png', 'avatar.png',
          'b1111111-1111-4111-8111-111111111111');
  delete from public.files where id = 'b6666666-6666-4666-8666-666666666666';

  select count(*) into v_after from public.storage_cleanup_jobs;
  if v_after <> v_before then
    raise exception 'Limpieza: borrar un avatar encoló un trabajo';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 5. Borrar una transacción elimina su comprobante y encola la ruta.
-- ---------------------------------------------------------------------------
do $$
declare
  v_tx uuid := 'b7777777-7777-4777-8777-777777777777';
begin
  insert into public.transactions
    (id, owner_id, project_id, type, amount, description, created_by)
  values (v_tx, 'b1111111-1111-4111-8111-111111111111',
          'b2222222-2222-4222-8222-222222222222', 'expense', 25,
          'Gasto con comprobante', 'b1111111-1111-4111-8111-111111111111');

  insert into public.files
    (id, owner_id, transaction_id, bucket, storage_path, file_name, uploaded_by)
  values ('b8888888-8888-4888-8888-888888888888',
          'b1111111-1111-4111-8111-111111111111', v_tx,
          'finance-receipts', 'b1111111/receipts/comprobante.pdf',
          'comprobante.pdf', 'b1111111-1111-4111-8111-111111111111');

  delete from public.transactions where id = v_tx;

  if exists (select 1 from public.files where id = 'b8888888-8888-4888-8888-888888888888') then
    raise exception 'Limpieza: la transacción no borró su comprobante';
  end if;
  if not exists (
    select 1 from public.storage_cleanup_jobs
     where bucket = 'finance-receipts'
       and object_path = 'b1111111/receipts/comprobante.pdf'
       and status = 'pending'
  ) then
    raise exception 'Limpieza: el comprobante no se encoló';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 6. Si la transacción externa hace ROLLBACK, el trabajo desaparece.
-- ---------------------------------------------------------------------------
savepoint antes_del_rollback;

do $$
begin
  insert into public.files
    (id, owner_id, project_id, bucket, storage_path, file_name, uploaded_by)
  values ('baaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
          'b1111111-1111-4111-8111-111111111111',
          'b2222222-2222-4222-8222-222222222222',
          'task-evidence', 'b1111111/tasks/rollback.pdf',
          'rollback.pdf', 'b1111111-1111-4111-8111-111111111111');
  delete from public.files where id = 'baaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';

  if not exists (
    select 1 from public.storage_cleanup_jobs
     where bucket = 'task-evidence'
       and object_path = 'b1111111/tasks/rollback.pdf'
  ) then
    raise exception 'Limpieza: no se encoló antes del rollback';
  end if;
end $$;

rollback to savepoint antes_del_rollback;

do $$
begin
  if exists (
    select 1 from public.storage_cleanup_jobs
     where bucket = 'task-evidence'
       and object_path = 'b1111111/tasks/rollback.pdf'
  ) then
    raise exception 'Limpieza: el ROLLBACK no deshizo el trabajo encolado';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 7. Restricciones de ruta: no se aceptan prefijos, '..' ni barras iniciales.
-- ---------------------------------------------------------------------------
do $$
declare
  v_ok boolean;
  v_bad text;
begin
  foreach v_bad in array array['/absoluta.pdf', '../fuera.pdf', 'a/../../b.pdf', ''] loop
    v_ok := false;
    begin
      insert into public.storage_cleanup_jobs (bucket, object_path)
      values ('task-evidence', v_bad);
    exception when check_violation then v_ok := true;
    end;
    if not v_ok then
      raise exception 'Limpieza: se aceptó una ruta insegura (%)', v_bad;
    end if;
  end loop;

  v_ok := false;
  begin
    insert into public.storage_cleanup_jobs (bucket, object_path)
    values ('avatars', 'b1111111/avatar.png');
  exception when check_violation then v_ok := true;
  end;
  if not v_ok then
    raise exception 'Limpieza: la cola aceptó el bucket avatars';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 8. anon y authenticated no pueden leer la cola ni ejecutar el worker.
-- ---------------------------------------------------------------------------
set local role anon;
do $$
declare v_ok boolean;
begin
  v_ok := false;
  begin
    perform 1 from public.storage_cleanup_jobs limit 1;
  exception when insufficient_privilege then v_ok := true;
  end;
  if not v_ok then raise exception 'anon: pudo leer storage_cleanup_jobs'; end if;

  v_ok := false;
  begin
    perform public.claim_storage_cleanup_jobs(1);
  exception when insufficient_privilege then v_ok := true;
  end;
  if not v_ok then raise exception 'anon: pudo reclamar trabajos'; end if;
end $$;
reset role;

set local role authenticated;
set local request.jwt.claims = '{"sub":"b1111111-1111-4111-8111-111111111111","role":"authenticated"}';
set local request.jwt.claim.sub = 'b1111111-1111-4111-8111-111111111111';
do $$
declare v_ok boolean;
begin
  v_ok := false;
  begin
    perform 1 from public.storage_cleanup_jobs limit 1;
  exception when insufficient_privilege then v_ok := true;
  end;
  if not v_ok then raise exception 'authenticated: pudo leer storage_cleanup_jobs'; end if;

  v_ok := false;
  begin
    insert into public.storage_cleanup_jobs (bucket, object_path)
    values ('task-evidence', 'b1111111/tasks/inyectado.pdf');
  exception when insufficient_privilege then v_ok := true;
  end;
  if not v_ok then raise exception 'authenticated: pudo insertar en la cola'; end if;

  v_ok := false;
  begin
    perform public.finish_storage_cleanup_job(
      'b1111111-1111-4111-8111-111111111111', 'done', null, null);
  exception when insufficient_privilege then v_ok := true;
  end;
  if not v_ok then raise exception 'authenticated: pudo cerrar trabajos'; end if;
end $$;
reset role;

select 'Pruebas de limpieza de Storage superadas' as resultado;
rollback;
