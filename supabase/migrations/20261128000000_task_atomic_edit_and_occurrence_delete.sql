-- Remediación local (NO aplicada en producción).
--
-- 1) RPC transaccional para editar título/descripción de la tarea y la fecha
--    de una sola ocurrencia en una misma operación.
-- 2) Permite borrar una ocurrencia suelta de tareas personales sin debilitar
--    las políticas de proyectos compartidos.
--
-- La RPC es SECURITY INVOKER: no hay service_role ni SECURITY DEFINER. Las
-- políticas RLS existentes (`tasks_update`, `occurrences_update`) siguen siendo
-- la única fuente de autorización; si una de las dos UPDATE no afecta filas,
-- se lanza una excepción y PostgreSQL revierte toda la llamada.

create or replace function public.update_task_and_occurrence(
  p_task_id uuid,
  p_occurrence_id uuid,
  p_title text,
  p_description text,
  p_due_date date
)
returns void
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_task_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Se requiere una sesión válida.' using errcode = '42501';
  end if;

  if p_title is null or char_length(btrim(p_title)) not between 1 and 160 then
    raise exception 'Título no válido.' using errcode = '23514';
  end if;

  if p_due_date is null then
    raise exception 'Fecha no válida.' using errcode = '23514';
  end if;

  -- Las SELECT también están sujetas a RLS: un usuario sin acceso no puede
  -- usar esta comprobación para descubrir tareas ajenas.
  select t.id into v_task_id
    from public.tasks t
   where t.id = p_task_id;

  if v_task_id is null then
    raise exception 'Tarea no disponible.' using errcode = '42501';
  end if;

  if not exists (
    select 1
      from public.task_occurrences o
     where o.id = p_occurrence_id
       and o.task_id = p_task_id
  ) then
    raise exception 'Ocurrencia no disponible.' using errcode = '42501';
  end if;

  if exists (
    select 1
      from public.task_occurrences o
     where o.task_id = p_task_id
       and o.due_date = p_due_date
       and o.id <> p_occurrence_id
  ) then
    raise exception 'Ya existe una ocurrencia en esa fecha.' using errcode = '23505';
  end if;

  update public.tasks
     set title = btrim(p_title),
         description = coalesce(p_description, '')
   where id = p_task_id;

  -- RLS puede devolver cero filas sin lanzar error: hay que detectarlo para
  -- revertir la UPDATE anterior.
  if not found then
    raise exception 'No tienes permiso para editar esta tarea.' using errcode = '42501';
  end if;

  update public.task_occurrences
     set due_date = p_due_date
   where id = p_occurrence_id
     and task_id = p_task_id;

  if not found then
    raise exception 'No tienes permiso para editar esta ocurrencia.' using errcode = '42501';
  end if;
end;
$$;

revoke all on function public.update_task_and_occurrence(uuid, uuid, text, text, date) from public;
grant execute on function public.update_task_and_occurrence(uuid, uuid, text, text, date) to authenticated;

-- La política original sólo cubría proyectos: has_project_role(NULL, ...) es
-- falso, por lo que no se podía borrar una ocurrencia de una tarea personal.
-- Se añade el caso personal con el mismo criterio que `tasks_delete`
-- (creador, no simple asignado). No se amplía ningún rol de proyecto.
drop policy if exists occurrences_delete on public.task_occurrences;
create policy occurrences_delete on public.task_occurrences for delete to authenticated
using (exists (
  select 1
    from public.tasks t
   where t.id = task_id
     and (
       (t.project_id is null and t.created_by = auth.uid())
       or (t.project_id is not null and public.has_project_role(t.project_id, array['owner','admin']))
     )
));
