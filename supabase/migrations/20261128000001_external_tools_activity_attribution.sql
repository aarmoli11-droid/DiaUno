-- Remediación local (NO aplicada en producción).
--
-- Supersede la rama `external_tools` de la migración pendiente
-- 20261127000000_external_tools_activity_fix.sql. Ésta sólo corregía el
-- nombre de la columna, pero seguía atribuyendo las UPDATE al creador.
--
-- Comportamiento final del trigger `tools_activity` (INSERT/UPDATE):
--   INSERT -> actor = NEW.created_by (NOT NULL en la tabla).
--   UPDATE -> actor = auth.uid() (quien ejecutó realmente el cambio).
--   UPDATE sin auth.uid() -> no se escribe actividad: atribuir al creador
--   sería falso y actor_id es NOT NULL.
--
-- No cambia SECURITY DEFINER, search_path, owners ni grants. No abre acceso
-- a `activity_log` (sigue con política SELECT). Tampoco usa service_role.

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
    if tg_op = 'INSERT' then
      v_actor := new.created_by;
    elsif tg_op = 'UPDATE' then
      if auth.uid() is null then
        return new;
      end if;
      v_actor := auth.uid();
    end if;
  else
    v_project := new.id;
    v_actor := coalesce(new.updated_by, new.created_by);
  end if;

  if v_project is not null then
    -- Último recurso para ramas históricas: nunca para external_tools UPDATE,
    -- que ya garantizó auth.uid() no nulo arriba.
    if v_actor is null then
      v_actor := auth.uid();
    end if;

    if v_actor is not null then
      insert into public.activity_log (project_id, actor_id, action, entity_type, entity_id)
      values (v_project, v_actor, v_action, v_entity, new.id);
    end if;
  end if;

  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;

-- El repositorio envía siempre el usuario autenticado, pero la política debe
-- impedir que una llamada directa a PostgREST atribuya la herramienta a otro.
-- Se conservan exactamente los roles permitidos originales.
drop policy if exists tools_insert on public.external_tools;
create policy tools_insert on public.external_tools for insert to authenticated
with check (
  created_by = auth.uid()
  and public.has_project_role(project_id, array['owner','admin','collaborator'])
);
