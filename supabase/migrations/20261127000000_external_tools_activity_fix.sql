-- Pendiente de aplicar: corrige la rama de `external_tools` de
-- `log_project_activity()`. La tabla no tiene columna `updated_by`; la
-- referencia `new.updated_by` sólo se evalúa si `created_by` es nulo, pero es
-- una bomba de tiempo y produce un error genérico si llega a evaluarse.
-- No cambia RLS ni añade service_role: mantiene `security definer` y el autor
-- real de la fila.
--
-- NO aplicada en producción durante esta tarea.

create or replace function public.log_project_activity()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_project uuid;
  v_actor uuid;
  v_entity text;
  v_action text;
begin
  v_entity := tg_table_name;
  v_action := lower(tg_op);

  if tg_table_name = 'tasks' then
    v_project := new.project_id;
    v_actor := coalesce(new.updated_by, new.created_by);
  elsif tg_table_name = 'task_occurrences' then
    select project_id, created_by into v_project, v_actor
      from public.tasks where id = new.task_id;
  elsif tg_table_name = 'external_tools' then
    v_project := new.project_id;
    v_actor := new.created_by;
  else
    v_project := new.id;
    v_actor := coalesce(new.updated_by, new.created_by);
  end if;

  if v_project is not null then
    insert into public.activity_log (project_id, actor_id, action, entity_type, entity_id)
    values (v_project, coalesce(v_actor, auth.uid()), v_action, v_entity, new.id);
  end if;

  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;
