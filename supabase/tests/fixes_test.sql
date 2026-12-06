-- Pruebas SQL reales contra el backend (transacción con ROLLBACK: no deja datos).
-- Ejecutar: supabase db query --local -f supabase/tests/fixes_test.sql

begin;

insert into auth.users (id, email, encrypted_password, created_at, updated_at)
values
  ('11111111-1111-4111-8111-111111111111', 'owner_test@example.invalid', '', now(), now()),
  ('22222222-2222-4222-8222-222222222222', 'other_test@example.invalid', '', now(), now()),
  ('99999999-9999-4999-8999-999999999999', 'collab_test@example.invalid', '', now(), now());

insert into public.projects (id, owner_id, name, created_by, updated_by)
values ('33333333-3333-4333-8333-333333333333',
        '11111111-1111-4111-8111-111111111111', 'Proyecto prueba',
        '11111111-1111-4111-8111-111111111111',
        '11111111-1111-4111-8111-111111111111');

insert into public.project_members (project_id, user_id, role, invited_by)
values ('33333333-3333-4333-8333-333333333333',
        '99999999-9999-4999-8999-999999999999', 'collaborator',
        '11111111-1111-4111-8111-111111111111');

insert into public.tasks (id, project_id, created_by, title, start_date)
values
  ('44444444-4444-4444-8444-444444444444', '33333333-3333-4333-8333-333333333333',
   '11111111-1111-4111-8111-111111111111', 'Tarea de proyecto', '2026-02-01'),
  ('55555555-5555-4555-8555-555555555555', null,
   '11111111-1111-4111-8111-111111111111', 'Tarea personal', '2026-02-01'),
  ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', '33333333-3333-4333-8333-333333333333',
   '11111111-1111-4111-8111-111111111111', 'Serie para RPC', '2026-04-01');

-- La fila de `files` (metadatos de evidencia) cascada por FK. El objeto de
-- Storage queda inaccesible al borrar la ocurrencia; su retención física se
-- documenta como pendiente y no se simula en estas pruebas.

-- IDs explícitos: permiten comprobar la identidad desde otras sesiones RLS.
delete from public.task_occurrences where task_id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
insert into public.task_occurrences (id, task_id, due_date)
values
  ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', '2026-04-01'),
  ('cccccccc-cccc-4ccc-8ccc-cccccccccccc', 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', '2026-04-08');
delete from public.task_occurrences where task_id = '55555555-5555-4555-8555-555555555555';
insert into public.task_occurrences (id, task_id, due_date)
values ('eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee', '55555555-5555-4555-8555-555555555555', '2026-02-01');

-- ---------------------------------------------------------------------------
-- Jardín: tarea personal con project_id NULL y sin duplicados.
-- ---------------------------------------------------------------------------
update public.task_occurrences
   set status = 'completed', completed_by = '11111111-1111-4111-8111-111111111111'
 where task_id in ('44444444-4444-4444-8444-444444444444',
                   '55555555-5555-4555-8555-555555555555');

-- Segunda transición para comprobar que no se crea un segundo evento.
update public.task_occurrences
   set status = 'pending'
 where task_id = '55555555-5555-4555-8555-555555555555';
update public.task_occurrences
   set status = 'completed'
 where task_id = '55555555-5555-4555-8555-555555555555';

do $$
declare
  v_total integer;
  v_personal integer;
  v_tipo text;
  v_duplicados integer;
  v_flower text;
begin
  select count(*) into v_total from public.garden_progress_events
   where user_id = '11111111-1111-4111-8111-111111111111';
  if v_total <> 2 then
    raise exception 'Jardín: esperaba 2 eventos, obtuve %', v_total;
  end if;

  select count(*) into v_personal from public.garden_progress_events
   where project_id is null and occurrence_id in (
     select id from public.task_occurrences
      where task_id = '55555555-5555-4555-8555-555555555555');
  if v_personal <> 1 then
    raise exception 'Jardín: la tarea personal no generó exactamente 1 evento';
  end if;

  select event_type, flower_type into v_tipo, v_flower
    from public.garden_progress_events
   where project_id is null;
  if v_tipo <> 'task_completed' then
    raise exception 'Jardín: el evento personal cambió de tipo (%)', v_tipo;
  end if;
  if v_flower is null then
    raise exception 'Jardín: falta flower_type determinista';
  end if;

  select count(*) into v_duplicados
    from (select occurrence_id from public.garden_progress_events
           where occurrence_id is not null group by occurrence_id having count(*) > 1) d;
  if v_duplicados <> 0 then
    raise exception 'Jardín: hay eventos duplicados por ocurrencia';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- Reprogramación y borrado: unicidad task_id + due_date e historial del jardín.
-- ---------------------------------------------------------------------------
do $$
declare
  v_task uuid := '44444444-4444-4444-8444-444444444444';
  v_project uuid := '33333333-3333-4333-8333-333333333333';
  v_first uuid;
  v_second uuid;
  v_rechazado boolean := false;
  v_eventos integer;
  v_puntos bigint;
  v_huerfanos integer;
  v_file uuid;
begin
  select id into v_first from public.task_occurrences
   where task_id = v_task order by due_date limit 1;

  insert into public.files (id, owner_id, project_id, occurrence_id, bucket,
                            storage_path, file_name, uploaded_by)
  values (gen_random_uuid(), '11111111-1111-4111-8111-111111111111', v_project,
          v_first, 'task-evidence',
          '11111111-1111-4111-8111-111111111111/tasks/' || v_first::text || '/ev.pdf',
          'ev.pdf', '11111111-1111-4111-8111-111111111111')
  returning id into v_file;

  insert into public.task_occurrences (id, task_id, due_date)
  values (gen_random_uuid(), v_task, (select due_date + 1 from public.task_occurrences where id = v_first))
  returning id into v_second;

  begin
    update public.task_occurrences set due_date = (select due_date from public.task_occurrences where id = v_second)
     where id = v_first;
  exception when others then v_rechazado := true;
  end;
  if not v_rechazado then
    raise exception 'Reprogramación: duplicó task_id + due_date';
  end if;

  select count(*), coalesce(sum(points), 0) into v_eventos, v_puntos
    from public.garden_progress_events where project_id = v_project;

  delete from public.tasks where id = v_task;

  select count(*) into v_huerfanos
    from public.garden_progress_events
   where project_id = v_project and occurrence_id is null;
  if v_huerfanos <> v_eventos then
    raise exception 'Jardín: el borrado de la tarea eliminó eventos de historial';
  end if;

  if (select garden_points from public.project_progress where project_id = v_project)
     <> v_puntos then
    raise exception 'Jardín: el borrado de la tarea cambió los puntos';
  end if;

  if exists (select 1 from public.files where id = v_file) then
    raise exception 'Borrado de tarea: no cascadó la evidencia';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- RPC atómica, borrado de ocurrencia e historial del jardín.
-- Se comprueba auth.uid() antes de cualquier assertions RLS.
-- ---------------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"11111111-1111-4111-8111-111111111111","role":"authenticated"}';
set local request.jwt.claim.sub = '11111111-1111-4111-8111-111111111111';

do $$
declare
  v_title text;
  v_due date;
  v_rechazado boolean := false;
  v_comments integer;
  v_times integer;
  v_files integer;
  v_event uuid;
  v_puntos_inicio bigint;
  v_puntos_fin bigint;
begin
  if auth.uid() is distinct from '11111111-1111-4111-8111-111111111111'::uuid then
    raise exception 'JWT: auth.uid() no devolvió al owner (%)', auth.uid();
  end if;

  insert into public.task_comments (occurrence_id, author_id, body)
  values ('cccccccc-cccc-4ccc-8ccc-cccccccccccc', auth.uid(), 'Comentario de prueba');
  insert into public.time_entries (owner_id, project_id, occurrence_id, started_at)
  values (auth.uid(), '33333333-3333-4333-8333-333333333333',
          'cccccccc-cccc-4ccc-8ccc-cccccccccccc', now());
  insert into public.files (owner_id, project_id, occurrence_id, bucket,
                            storage_path, file_name, uploaded_by)
  values (auth.uid(), '33333333-3333-4333-8333-333333333333',
          'cccccccc-cccc-4ccc-8ccc-cccccccccccc', 'task-evidence',
          auth.uid()::text || '/tasks/cccccccc-cccc-4ccc-8ccc-cccccccccccc/ev.png',
          'ev.png', auth.uid());

  update public.task_occurrences
     set status = 'completed', completed_by = auth.uid()
   where id = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';

  select id into v_event from public.garden_progress_events
   where occurrence_id = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';
  if v_event is null then
    raise exception 'Jardín: la ocurrencia completada no generó evento';
  end if;
  select coalesce(sum(points), 0) into v_puntos_inicio
    from public.garden_progress_events
   where project_id = '33333333-3333-4333-8333-333333333333';

  perform public.update_task_and_occurrence(
    'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
    'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
    'Título RPC', 'Descripción RPC', '2026-04-03'::date
  );

  select title into v_title from public.tasks
   where id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  if v_title <> 'Título RPC' then
    raise exception 'RPC: no actualizó el título de la serie';
  end if;
  select due_date into v_due from public.task_occurrences
   where id = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
  if v_due <> '2026-04-03'::date then
    raise exception 'RPC: no actualizó la fecha de la ocurrencia';
  end if;
  select due_date into v_due from public.task_occurrences
   where id = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';
  if v_due <> '2026-04-08'::date then
    raise exception 'RPC: alteró otra ocurrencia de la serie';
  end if;

  begin
    perform public.update_task_and_occurrence(
      'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
      'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
      'NO DEBE GUARDARSE', 'NO DEBE GUARDARSE', '2026-04-08'::date
    );
  exception when others then v_rechazado := true;
  end;
  if not v_rechazado then
    raise exception 'RPC: aceptó una fecha duplicada';
  end if;

  select title into v_title from public.tasks
   where id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  if v_title <> 'Título RPC' then
    raise exception 'RPC: no revirtió el título al fallar la fecha';
  end if;

  delete from public.task_occurrences
   where id = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';
  if not found then
    raise exception 'RLS: el owner no pudo borrar una ocurrencia de su proyecto';
  end if;
  select count(*) into v_comments from public.task_comments
   where occurrence_id = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';
  select count(*) into v_times from public.time_entries
   where occurrence_id = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';
  select count(*) into v_files from public.files
   where occurrence_id = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';
  if v_comments <> 0 or v_times <> 0 or v_files <> 0 then
    raise exception 'Borrado de ocurrencia: no cascadaron comentarios/evidencia/tiempo';
  end if;

  if not exists (select 1 from public.garden_progress_events where id = v_event) then
    raise exception 'Jardín: se eliminó el evento histórico';
  end if;
  if (select occurrence_id from public.garden_progress_events where id = v_event) is not null then
    raise exception 'Jardín: el evento conserva una ocurrencia borrada';
  end if;
  select coalesce(sum(points), 0) into v_puntos_fin
    from public.garden_progress_events
   where project_id = '33333333-3333-4333-8333-333333333333';
  if v_puntos_fin <> v_puntos_inicio then
    raise exception 'Jardín: el borrado de ocurrencia cambió los puntos';
  end if;

  if not exists (select 1 from public.tasks
                  where id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa') then
    raise exception 'Borrado de ocurrencia: se eliminó la tarea completa';
  end if;
  if not exists (select 1 from public.task_occurrences
                  where id = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb') then
    raise exception 'Borrado de ocurrencia: se eliminaron las demás fechas';
  end if;

  select coalesce(sum(points), 0) into v_puntos_inicio
    from public.garden_progress_events
   where user_id = '11111111-1111-4111-8111-111111111111' and project_id is null;
  delete from public.task_occurrences
   where id = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee';
  if not exists (select 1 from public.tasks
                  where id = '55555555-5555-4555-8555-555555555555') then
    raise exception 'RLS: no se pudo borrar una ocurrencia personal';
  end if;
  if not exists (select 1 from public.garden_progress_events
                  where project_id is null and occurrence_id is null) then
    raise exception 'Jardín: se perdió el evento de la tarea personal';
  end if;
  select coalesce(sum(points), 0) into v_puntos_fin
    from public.garden_progress_events
   where user_id = '11111111-1111-4111-8111-111111111111' and project_id is null;
  if v_puntos_fin <> v_puntos_inicio then
    raise exception 'Jardín: cambiaron los puntos personales';
  end if;
end $$;

reset role;

-- Un usuario ajeno no puede usar la RPC ni descubrir la tarea por su id.
set local role authenticated;
set local request.jwt.claims = '{"sub":"22222222-2222-4222-8222-222222222222","role":"authenticated"}';
set local request.jwt.claim.sub = '22222222-2222-4222-8222-222222222222';

do $$
declare v_rechazado boolean := false;
begin
  if auth.uid() is distinct from '22222222-2222-4222-8222-222222222222'::uuid then
    raise exception 'JWT: auth.uid() no devolvió al usuario ajeno (%)', auth.uid();
  end if;
  begin
    perform public.update_task_and_occurrence(
      'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
      'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
      'Edición ajena', 'Edición ajena', '2026-05-01'::date
    );
  exception when others then v_rechazado := true;
  end;
  if not v_rechazado then raise exception 'RLS: usuario ajeno ejecutó la RPC'; end if;
end $$;

reset role;

do $$
begin
  if not exists (
    select 1 from public.tasks
     where id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
       and title = 'Título RPC'
  ) then
    raise exception 'RLS: la RPC ajena modificó la tarea';
  end if;
end $$;

-- Herramientas: el check exige esquema http/https y el trigger de actividad
-- no debe romperse con una URL válida.
do $$
declare v_ok boolean;
begin
  insert into public.external_tools (project_id, name, url, created_by)
  values ('33333333-3333-4333-8333-333333333333', 'Enlace válido',
          'https://ejemplo.com', '11111111-1111-4111-8111-111111111111');

  v_ok := false;
  begin
    insert into public.external_tools (project_id, name, url, created_by)
    values ('33333333-3333-4333-8333-333333333333', 'Sin esquema',
            'www.ejemplo.com', '11111111-1111-4111-8111-111111111111');
  exception when others then v_ok := true;
  end;
  if not v_ok then raise exception 'Herramientas: aceptó una URL sin https://'; end if;
end $$;

-- INSERT atribuido al creador real.
do $$
declare v_actor uuid;
begin
  insert into public.external_tools (id, project_id, name, url, created_by)
  values ('dddddddd-dddd-4ddd-8ddd-dddddddddddd',
          '33333333-3333-4333-8333-333333333333', 'Herramienta actividad',
          'https://ejemplo.com/tool', '11111111-1111-4111-8111-111111111111');

  select actor_id into v_actor from public.activity_log
   where entity_type = 'external_tools'
     and entity_id = 'dddddddd-dddd-4ddd-8ddd-dddddddddddd'
     and action = 'insert';
  if v_actor is distinct from '11111111-1111-4111-8111-111111111111'::uuid then
    raise exception 'Herramientas: INSERT no atribuyó a NEW.created_by (%)', v_actor;
  end if;
end $$;

-- UPDATE de tareas y herramientas atribuido a quien lo ejecuta, no al creador
-- original. La edición de herramientas está disponible en la app desde que la
-- migración 20261206000000 restauró UPDATE para `authenticated`.
set local role authenticated;
set local request.jwt.claims = '{"sub":"99999999-9999-4999-8999-999999999999","role":"authenticated"}';
set local request.jwt.claim.sub = '99999999-9999-4999-8999-999999999999';

do $$
begin
  if auth.uid() is distinct from '99999999-9999-4999-8999-999999999999'::uuid then
    raise exception 'JWT: auth.uid() no devolvió al colaborador (%)', auth.uid();
  end if;
  update public.tasks
     set title = 'Actualizado por colaborador'
   where id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  if not found then
    raise exception 'RLS: el colaborador no pudo actualizar la tarea';
  end if;

  update public.external_tools
     set name = 'Herramienta editada por colaborador'
   where id = 'dddddddd-dddd-4ddd-8ddd-dddddddddddd';
  if not found then
    raise exception 'RLS: el colaborador no pudo actualizar la herramienta';
  end if;
end $$;

reset role;

do $$
begin
  -- `created_at` usa now(), que es el inicio de la transacción: varias filas
  -- del mismo test comparten marca. Se comprueba el actor exacto, no "la última".
  if not exists (
    select 1 from public.activity_log
     where entity_type = 'tasks'
       and entity_id = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa'
       and action = 'update'
       and actor_id = '99999999-9999-4999-8999-999999999999'::uuid
  ) then
    raise exception 'Tareas: UPDATE no se atribuyó a auth.uid() del colaborador';
  end if;

  if not exists (
    select 1 from public.activity_log
     where entity_type = 'external_tools'
       and entity_id = 'dddddddd-dddd-4ddd-8ddd-dddddddddddd'
       and action = 'update'
       and actor_id = '99999999-9999-4999-8999-999999999999'::uuid
  ) then
    raise exception 'Herramientas: UPDATE no se atribuyó a auth.uid() del colaborador';
  end if;
end $$;

-- created_by debe ser siempre el usuario autenticado, aunque tenga rol.
set local role authenticated;
set local request.jwt.claims = '{"sub":"11111111-1111-4111-8111-111111111111","role":"authenticated"}';
set local request.jwt.claim.sub = '11111111-1111-4111-8111-111111111111';

do $$
declare v_rechazado boolean := false;
begin
  if auth.uid() is distinct from '11111111-1111-4111-8111-111111111111'::uuid then
    raise exception 'JWT: auth.uid() no devolvió al owner (%)', auth.uid();
  end if;
  begin
    insert into public.external_tools (project_id, name, url, created_by)
    values ('33333333-3333-4333-8333-333333333333', 'Suplantación',
            'https://ejemplo.com', '99999999-9999-4999-8999-999999999999');
  exception when others then v_rechazado := true;
  end;
  if not v_rechazado then
    raise exception 'RLS: created_by pudo atribuirse a otro usuario';
  end if;
end $$;

reset role;

-- ---------------------------------------------------------------------------
-- Distribuciones: INSERT / UPDATE / DELETE en amount, percent y equal.
-- ---------------------------------------------------------------------------
insert into public.transactions (id, owner_id, type, amount, description, created_by)
values ('66666666-6666-4666-8666-666666666666',
        '11111111-1111-4111-8111-111111111111', 'expense', 100,
        'Gasto prueba', '11111111-1111-4111-8111-111111111111');
insert into public.subscriptions (id, owner_id, name, amount, created_by)
values ('77777777-7777-4777-8777-777777777777',
        '11111111-1111-4111-8111-111111111111', 'Suscripción prueba', 50,
        '11111111-1111-4111-8111-111111111111');

-- amount: 60 + 30 cabe; 60 + 50 debe fallar; UPDATE que excede debe fallar; DELETE libera.
do $$
declare v_id1 uuid := gen_random_uuid(); v_id2 uuid := gen_random_uuid(); v_rechazado boolean;
begin
  insert into public.cost_distributions (id, source_type, source_id, project_id, mode, share_value)
  values (v_id1, 'expense', '66666666-6666-4666-8666-666666666666',
          '33333333-3333-4333-8333-333333333333', 'amount', 60);
  insert into public.cost_distributions (id, source_type, source_id, project_id, mode, share_value)
  values (v_id2, 'expense', '66666666-6666-4666-8666-666666666666',
          '33333333-3333-4333-8333-333333333333', 'amount', 30);

  v_rechazado := false;
  begin
    insert into public.cost_distributions (source_type, source_id, project_id, mode, share_value)
    values ('expense', '66666666-6666-4666-8666-666666666666',
            '33333333-3333-4333-8333-333333333333', 'amount', 50);
  exception when others then v_rechazado := true;
  end;
  if not v_rechazado then raise exception 'amount: no rechazó suma superior al total'; end if;

  v_rechazado := false;
  begin
    update public.cost_distributions set share_value = 80 where id = v_id2;
  exception when others then v_rechazado := true;
  end;
  if not v_rechazado then raise exception 'amount: no rechazó UPDATE superior al total'; end if;

  delete from public.cost_distributions where id = v_id2;
  insert into public.cost_distributions (source_type, source_id, project_id, mode, share_value)
  values ('expense', '66666666-6666-4666-8666-666666666666',
          '33333333-3333-4333-8333-333333333333', 'amount', 40);
end $$;

-- amount en suscripción: el total correcto es el de la suscripción (50).
do $$
declare v_rechazado boolean;
begin
  v_rechazado := false;
  begin
    insert into public.cost_distributions (source_type, source_id, project_id, mode, share_value)
    values ('subscription', '77777777-7777-4777-8777-777777777777',
            '33333333-3333-4333-8333-333333333333', 'amount', 60);
  exception when others then v_rechazado := true;
  end;
  if not v_rechazado then raise exception 'amount: no validó contra el total de la suscripción'; end if;
end $$;

-- percent: 60 + 40 cabe; 60 + 50 debe fallar; DELETE permite reemplazar.
do $$
declare v_id uuid := gen_random_uuid(); v_rechazado boolean;
begin
  insert into public.cost_distributions (id, source_type, source_id, project_id, mode, share_value)
  values (v_id, 'expense', '66666666-6666-4666-8666-666666666666',
          '33333333-3333-4333-8333-333333333333', 'percent', 60);
  insert into public.cost_distributions (source_type, source_id, project_id, mode, share_value)
  values ('expense', '66666666-6666-4666-8666-666666666666',
          '33333333-3333-4333-8333-333333333333', 'percent', 40);

  v_rechazado := false;
  begin
    insert into public.cost_distributions (source_type, source_id, project_id, mode, share_value)
    values ('expense', '66666666-6666-4666-8666-666666666666',
            '33333333-3333-4333-8333-333333333333', 'percent', 50);
  exception when others then v_rechazado := true;
  end;
  if not v_rechazado then raise exception 'percent: no rechazó suma superior al 100'; end if;

  v_rechazado := false;
  begin
    update public.cost_distributions set share_value = 101 where id = v_id;
  exception when others then v_rechazado := true;
  end;
  if not v_rechazado then raise exception 'percent: no rechazó un porcentaje individual > 100'; end if;

  delete from public.cost_distributions
   where source_id = '66666666-6666-4666-8666-666666666666' and mode = 'percent';
end $$;

-- equal: exige 1 parte por participante, al menos uno, y reparto posible a céntimos.
do $$
declare
  v_id uuid := gen_random_uuid();
  v_rechazado boolean;
  v_count integer;
begin
  insert into public.cost_distributions (id, source_type, source_id, project_id, mode, share_value)
  values (v_id, 'expense', '66666666-6666-4666-8666-666666666666',
          '33333333-3333-4333-8333-333333333333', 'equal', 1);
  insert into public.cost_distributions (source_type, source_id, project_id, mode, share_value)
  values ('expense', '66666666-6666-4666-8666-666666666666',
          '33333333-3333-4333-8333-333333333333', 'equal', 1);

  v_rechazado := false;
  begin
    insert into public.cost_distributions (source_type, source_id, project_id, mode, share_value)
    values ('expense', '66666666-6666-4666-8666-666666666666',
            '33333333-3333-4333-8333-333333333333', 'equal', 2);
  exception when others then v_rechazado := true;
  end;
  if not v_rechazado then raise exception 'equal: aceptó partes desiguales'; end if;

  -- DELETE deja 1 participante: sigue siendo válido (100 € / 1 = 100 €).
  delete from public.cost_distributions
   where source_id = '66666666-6666-4666-8666-666666666666' and mode = 'equal'
     and id <> v_id;
  select count(*) into v_count from public.cost_distributions
   where source_id = '66666666-6666-4666-8666-666666666666' and mode = 'equal';
  if v_count <> 1 then raise exception 'equal: DELETE no se aplicó correctamente'; end if;

  -- Borrar el último participante también debe funcionar.
  delete from public.cost_distributions where id = v_id;
end $$;

-- ---------------------------------------------------------------------------
-- RLS / privilegios: proyecto ajeno, correos de perfiles, jardín y memberships.
-- ---------------------------------------------------------------------------
set local role authenticated;
set local request.jwt.claims = '{"sub":"22222222-2222-4222-8222-222222222222","role":"authenticated"}';
set local request.jwt.claim.sub = '22222222-2222-4222-8222-222222222222';

do $$
declare v_count integer; v_ok boolean;
begin
  if auth.uid() is distinct from '22222222-2222-4222-8222-222222222222'::uuid then
    raise exception 'JWT: auth.uid() no devolvió al usuario ajeno (%)', auth.uid();
  end if;

  select count(*) into v_count from public.projects
   where id = '33333333-3333-4333-8333-333333333333';
  if v_count <> 0 then raise exception 'RLS: usuario ajeno leyó el proyecto'; end if;

  if has_column_privilege('authenticated', 'public.profiles', 'email', 'SELECT') then
    raise exception 'Privacidad: email de perfiles sigue expuesto';
  end if;
  if not has_column_privilege('authenticated', 'public.profiles', 'display_name', 'SELECT') then
    raise exception 'Privacidad: display_name debería ser visible';
  end if;

  v_ok := false;
  begin
    insert into public.garden_progress_events (project_id, user_id, event_type, points)
    values ('33333333-3333-4333-8333-333333333333',
            '22222222-2222-4222-8222-222222222222', 'milestone', 10);
  exception when others then v_ok := true;
  end;
  if not v_ok then raise exception 'Jardín: un usuario insertó eventos arbitrarios'; end if;

  v_ok := false;
  begin
    insert into public.project_members (project_id, user_id, role)
    values ('33333333-3333-4333-8333-333333333333',
            '22222222-2222-4222-8222-222222222222', 'owner');
  exception when others then v_ok := true;
  end;
  if not v_ok then raise exception 'Roles: un usuario ajeno se asignó owner'; end if;

  v_ok := false;
  begin
    insert into public.external_tools (project_id, name, url, created_by)
    values ('33333333-3333-4333-8333-333333333333', 'Herramienta ajena',
            'https://ejemplo.com', '22222222-2222-4222-8222-222222222222');
  exception when others then v_ok := true;
  end;
  if not v_ok then raise exception 'RLS: un usuario ajeno creó una herramienta'; end if;

  -- Las políticas no lanzan error: simplemente no afectan filas. Se comprueba
  -- tras volver a postgres que la tarea personal sigue intacta.
  update public.tasks set title = 'Editada por ajeno'
   where id = '55555555-5555-4555-8555-555555555555';
  delete from public.tasks
   where id = '55555555-5555-4555-8555-555555555555';
end $$;

reset role;

do $$
begin
  if not exists (
    select 1 from public.tasks
     where id = '55555555-5555-4555-8555-555555555555'
       and title = 'Tarea personal'
  ) then
    raise exception 'RLS: un usuario ajeno modificó o borró una tarea';
  end if;
end $$;

select 'Todas las pruebas SQL pasaron' as resultado;
rollback;
