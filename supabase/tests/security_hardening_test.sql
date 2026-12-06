-- Pruebas de endurecimiento de privilegios (transacción con ROLLBACK).
-- Ejecutar con:
--   docker exec -i supabase_db_D_aUno psql -U postgres -d postgres \
--     -v ON_ERROR_STOP=1 -f - < supabase/tests/security_hardening_test.sql
--
-- Demuestra que:
--   * anon no tiene DML, TRUNCATE ni EXECUTE sobre refresh_project_progress;
--   * authenticated conserva sólo las operaciones que usa Flutter;
--   * las operaciones legítimas y los triggers del Jardín siguen funcionando;
--   * profiles.email sigue protegido.

begin;

-- ---------------------------------------------------------------------------
-- Fixtures. Se crean como postgres para no depender de privilegios de cliente.
-- ---------------------------------------------------------------------------
insert into auth.users (id, email, encrypted_password, created_at, updated_at)
values
  ('a1111111-1111-4111-8111-111111111111', 'hard_owner@example.invalid', '', now(), now()),
  ('a2222222-2222-4222-8222-222222222222', 'hard_collab@example.invalid', '', now(), now()),
  ('a3333333-3333-4333-8333-333333333333', 'hard_outsider@example.invalid', '', now(), now());

insert into public.projects (id, owner_id, name, created_by, updated_by)
values ('a4444444-4444-4444-8444-444444444444',
        'a1111111-1111-4111-8111-111111111111', 'Proyecto endurecido',
        'a1111111-1111-4111-8111-111111111111',
        'a1111111-1111-4111-8111-111111111111');

insert into public.project_members (project_id, user_id, role, invited_by)
values ('a4444444-4444-4444-8444-444444444444',
        'a2222222-2222-4222-8222-222222222222', 'collaborator',
        'a1111111-1111-4111-8111-111111111111');

insert into public.tasks (id, project_id, created_by, title, start_date, priority)
values ('a5555555-5555-4555-8555-555555555555',
        'a4444444-4444-4444-8444-444444444444',
        'a1111111-1111-4111-8111-111111111111',
        'Tarea endurecida', '2026-06-01', 'high');

-- El trigger create_first_occurrence debe haber creado una ocurrencia.
do $$
begin
  if not exists (
    select 1 from public.task_occurrences
     where task_id = 'a5555555-5555-4555-8555-555555555555'
  ) then
    raise exception 'Fixtures: la tarea no generó su primera ocurrencia';
  end if;
end $$;

-- Notificación de prueba para verificar UPDATE/DELETE legítimos.
insert into public.notifications (id, user_id, category, title, body)
values ('a6666666-6666-4666-8666-666666666666',
        'a1111111-1111-4111-8111-111111111111', 'system', 'Aviso', 'Cuerpo');

-- ---------------------------------------------------------------------------
-- anon: sin DML, sin TRUNCATE, sin EXECUTE de refresh_project_progress.
-- ---------------------------------------------------------------------------
set local role anon;

do $$
declare
  v_denied boolean;
begin
  if has_table_privilege('anon', 'public.projects', 'SELECT')
     or has_table_privilege('anon', 'public.projects', 'INSERT')
     or has_table_privilege('anon', 'public.projects', 'UPDATE')
     or has_table_privilege('anon', 'public.projects', 'DELETE') then
    raise exception 'anon: conserva DML sobre projects';
  end if;

  if has_table_privilege('anon', 'public.tasks', 'TRUNCATE')
     or has_table_privilege('anon', 'public.tasks', 'REFERENCES')
     or has_table_privilege('anon', 'public.tasks', 'TRIGGER') then
    raise exception 'anon: conserva privilegios estructurales';
  end if;

  if has_function_privilege('anon', 'public.refresh_project_progress(uuid)', 'EXECUTE') then
    raise exception 'anon: puede ejecutar refresh_project_progress';
  end if;

  v_denied := false;
  begin
    perform public.refresh_project_progress('a4444444-4444-4444-8444-444444444444'::uuid);
  exception when insufficient_privilege then v_denied := true;
  end;
  if not v_denied then
    raise exception 'anon: la llamada directa a refresh_project_progress no fue rechazada';
  end if;

  v_denied := false;
  begin
    perform 1 from public.projects limit 1;
  exception when insufficient_privilege then v_denied := true;
  end;
  if not v_denied then
    raise exception 'anon: pudo leer projects';
  end if;
end $$;

reset role;

-- ---------------------------------------------------------------------------
-- authenticated: privilegios retirados.
-- ---------------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a1111111-1111-4111-8111-111111111111","role":"authenticated"}';
set local request.jwt.claim.sub = 'a1111111-1111-4111-8111-111111111111';

do $$
declare
  v_denied boolean;
begin
  if auth.uid() is distinct from 'a1111111-1111-4111-8111-111111111111'::uuid then
    raise exception 'JWT: auth.uid() no devolvió al owner (%)', auth.uid();
  end if;

  if has_table_privilege('authenticated', 'public.tasks', 'TRUNCATE')
     or has_table_privilege('authenticated', 'public.tasks', 'REFERENCES')
     or has_table_privilege('authenticated', 'public.tasks', 'TRIGGER') then
    raise exception 'authenticated: conserva privilegios estructurales';
  end if;

  if has_function_privilege('authenticated', 'public.refresh_project_progress(uuid)', 'EXECUTE') then
    raise exception 'authenticated: puede ejecutar refresh_project_progress';
  end if;

  -- TRUNCATE real: debe fallar por permisos.
  v_denied := false;
  begin
    truncate public.tasks;
  exception when insufficient_privilege then v_denied := true;
  end;
  if not v_denied then raise exception 'authenticated: pudo ejecutar TRUNCATE'; end if;

  -- activity_log: sólo lectura; lo escribe el trigger SECURITY DEFINER.
  v_denied := false;
  begin
    insert into public.activity_log (project_id, actor_id, action, entity_type)
    values ('a4444444-4444-4444-8444-444444444444',
            auth.uid(), 'insert', 'tasks');
  exception when insufficient_privilege then v_denied := true;
  end;
  if not v_denied then raise exception 'activity_log: el cliente pudo insertar'; end if;

  -- garden_progress_events: sólo lo escribe el trigger/definer.
  v_denied := false;
  begin
    insert into public.garden_progress_events
      (project_id, user_id, event_type, points)
    values ('a4444444-4444-4444-8444-444444444444', auth.uid(), 'milestone', 10);
  exception when insufficient_privilege then v_denied := true;
  end;
  if not v_denied then
    raise exception 'garden_progress_events: el cliente pudo insertar';
  end if;

  -- project_progress: sólo lo escribe refresh_project_progress().
  v_denied := false;
  begin
    insert into public.project_progress (project_id, progress_percent)
    values ('a4444444-4444-4444-8444-444444444444', 50);
  exception when insufficient_privilege then v_denied := true;
  end;
  if not v_denied then raise exception 'project_progress: el cliente pudo insertar'; end if;

  -- invoices: sin pantalla; el cliente no escribe.
  v_denied := false;
  begin
    insert into public.invoices (owner_id, project_id, number, amount)
    values (auth.uid(), 'a4444444-4444-4444-8444-444444444444', 'X-1', 10);
  exception when insufficient_privilege then v_denied := true;
  end;
  if not v_denied then raise exception 'invoices: el cliente pudo insertar'; end if;

  -- files: se inserta y se lee, pero no se actualiza ni se borra directamente.
  insert into public.files (owner_id, project_id, occurrence_id, bucket,
                            storage_path, file_name, uploaded_by)
  select auth.uid(), 'a4444444-4444-4444-8444-444444444444', o.id,
         'task-evidence',
         auth.uid()::text || '/tasks/' || o.id::text || '/hard.pdf',
         'hard.pdf', auth.uid()
    from public.task_occurrences o
   where o.task_id = 'a5555555-5555-4555-8555-555555555555';

  v_denied := false;
  begin
    update public.files set file_name = 'otro.pdf'
     where project_id = 'a4444444-4444-4444-8444-444444444444';
  exception when insufficient_privilege then v_denied := true;
  end;
  if not v_denied then raise exception 'files: el cliente pudo actualizar metadatos'; end if;

  v_denied := false;
  begin
    delete from public.files
     where project_id = 'a4444444-4444-4444-8444-444444444444';
  exception when insufficient_privilege then v_denied := true;
  end;
  if not v_denied then raise exception 'files: el cliente pudo borrar metadatos'; end if;

  -- cost_distributions: INSERT/DELETE sí, UPDATE no.
  insert into public.transactions (id, owner_id, type, amount, description, created_by)
  values ('a7777777-7777-4777-8777-777777777777',
          auth.uid(), 'expense', 10, 'Gasto endurecido', auth.uid());
  insert into public.cost_distributions
    (source_type, source_id, project_id, mode, share_value)
  values ('expense', 'a7777777-7777-4777-8777-777777777777',
          'a4444444-4444-4444-8444-444444444444', 'amount', 10);

  v_denied := false;
  begin
    update public.cost_distributions set share_value = 5
     where source_id = 'a7777777-7777-4777-8777-777777777777';
  exception when insufficient_privilege then v_denied := true;
  end;
  if not v_denied then raise exception 'cost_distributions: el cliente pudo actualizar'; end if;

  -- task_comments: INSERT/SELECT sí; UPDATE/DELETE no.
  insert into public.task_comments (occurrence_id, author_id, body)
  select o.id, auth.uid(), 'Comentario endurecido'
    from public.task_occurrences o
   where o.task_id = 'a5555555-5555-4555-8555-555555555555';

  v_denied := false;
  begin
    update public.task_comments set body = 'editado'
     where author_id = auth.uid();
  exception when insufficient_privilege then v_denied := true;
  end;
  if not v_denied then raise exception 'task_comments: el cliente pudo editar'; end if;

  v_denied := false;
  begin
    delete from public.task_comments where author_id = auth.uid();
  exception when insufficient_privilege then v_denied := true;
  end;
  if not v_denied then raise exception 'task_comments: el cliente pudo borrar'; end if;

  -- notifications: SELECT/UPDATE/DELETE sí; INSERT no.
  update public.notifications set is_read = true
   where id = 'a6666666-6666-4666-8666-666666666666';
  delete from public.notifications
   where id = 'a6666666-6666-4666-8666-666666666666';

  v_denied := false;
  begin
    insert into public.notifications (user_id, category, title)
    values (auth.uid(), 'system', 'No permitida');
  exception when insufficient_privilege then v_denied := true;
  end;
  if not v_denied then raise exception 'notifications: el cliente pudo insertar'; end if;

  -- external_tools: INSERT/UPDATE/DELETE sí; RLS limita por rol.
  insert into public.external_tools (project_id, name, url, created_by)
  values ('a4444444-4444-4444-8444-444444444444', 'Herramienta',
          'https://ejemplo.com', auth.uid());

  update public.external_tools set name = 'editada'
   where project_id = 'a4444444-4444-4444-8444-444444444444';
  if not found then
    raise exception 'external_tools: UPDATE legítimo no aplicado';
  end if;

  -- Operaciones legítimas: actualizar tarea y completar ocurrencia.
  update public.tasks set title = 'Título legítimo'
   where id = 'a5555555-5555-4555-8555-555555555555';

  update public.task_occurrences
     set status = 'completed', completed_by = auth.uid()
   where task_id = 'a5555555-5555-4555-8555-555555555555';

  if not exists (
    select 1 from public.garden_progress_events
     where project_id = 'a4444444-4444-4444-8444-444444444444'
       and event_type = 'task_completed'
  ) then
    raise exception 'Jardín: completar la ocurrencia no generó el evento';
  end if;

  if not exists (
    select 1 from public.project_progress
     where project_id = 'a4444444-4444-4444-8444-444444444444'
       and completed_occurrences >= 1
       and garden_points = 30
  ) then
    raise exception 'Jardín: project_progress no se actualizó tras revocar EXECUTE';
  end if;

  -- activity_log lo sigue escribiendo el trigger, pese a no tener INSERT.
  if not exists (
    select 1 from public.activity_log
     where project_id = 'a4444444-4444-4444-8444-444444444444'
       and entity_type = 'tasks'
  ) then
    raise exception 'Actividad: el trigger dejó de escribir tras revocar INSERT';
  end if;
end $$;

reset role;

-- ---------------------------------------------------------------------------
-- profiles.email sigue sin ser seleccionable ni actualizable.
-- ---------------------------------------------------------------------------
do $$
begin
  if has_column_privilege('authenticated', 'public.profiles', 'email', 'SELECT') then
    raise exception 'Perfiles: email sigue expuesto en SELECT';
  end if;
  if has_column_privilege('authenticated', 'public.profiles', 'email', 'UPDATE') then
    raise exception 'Perfiles: email sigue expuesto en UPDATE';
  end if;
  if not has_column_privilege('authenticated', 'public.profiles', 'display_name', 'UPDATE') then
    raise exception 'Perfiles: falta UPDATE legítimo de display_name';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- Usuario ajeno: no ve ni modifica el proyecto tras el endurecimiento.
-- ---------------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"a3333333-3333-4333-8333-333333333333","role":"authenticated"}';
set local request.jwt.claim.sub = 'a3333333-3333-4333-8333-333333333333';

do $$
declare
  v_count integer;
begin
  if auth.uid() is distinct from 'a3333333-3333-4333-8333-333333333333'::uuid then
    raise exception 'JWT: auth.uid() no devolvió al usuario ajeno (%)', auth.uid();
  end if;
  select count(*) into v_count from public.projects
   where id = 'a4444444-4444-4444-8444-444444444444';
  if v_count <> 0 then raise exception 'RLS: el ajeno leyó el proyecto'; end if;

  update public.tasks set title = 'Ajeno'
   where id = 'a5555555-5555-4555-8555-555555555555';
  delete from public.tasks
   where id = 'a5555555-5555-4555-8555-555555555555';
end $$;

reset role;

do $$
begin
  if not exists (
    select 1 from public.tasks
     where id = 'a5555555-5555-4555-8555-555555555555'
       and title = 'Título legítimo'
  ) then
    raise exception 'RLS: el ajeno modificó o borró la tarea';
  end if;
end $$;

select 'Pruebas de endurecimiento superadas' as resultado;
rollback;
