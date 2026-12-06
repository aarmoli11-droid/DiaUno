-- Remediación local (NO aplicada en producción).
--
-- El CLI de Supabase crea las tablas de `public` con privilegios por defecto
-- que sólo incluyen REFERENCES/TRIGGER/TRUNCATE para `authenticated`. Las
-- políticas RLS existen, pero sin privilegios de tabla PostgREST no puede
-- siquiera ejecutar SELECT/INSERT/UPDATE/DELETE.
--
-- Se conceden explícitamente esos privilegios a `authenticated`, no a `anon`.
-- La autorización sigue siendo responsabilidad de RLS. `public.profiles` se
-- excluye del grant de tabla para no exponer `email`: allí se mantienen los
-- grants columnales de 20261118000500 y se añade UPDATE sólo en las columnas
-- que el cliente realmente edita.

grant select, insert, update, delete on
  public.activity_log,
  public.cost_distributions,
  public.events,
  public.external_tools,
  public.files,
  public.garden_progress_events,
  public.invoices,
  public.notifications,
  public.project_members,
  public.project_progress,
  public.projects,
  public.subscriptions,
  public.task_comments,
  public.task_occurrences,
  public.tasks,
  public.time_entries,
  public.transactions
to authenticated;

grant update (display_name, avatar_url, locale, timezone, theme_mode, onboarding_completed)
  on public.profiles to authenticated;
