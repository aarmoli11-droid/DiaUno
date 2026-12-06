-- Endurecimiento de privilegios (mínimo privilegio).
--
-- No se hace REVOKE ALL. Antes de retirar cada privilegio se comprobó su
-- consumidor real:
--   * Flutter (lib/**/data/*.dart).
--   * Funciones y triggers de las migraciones (pg_proc / pg_trigger).
--   * Pruebas SQL de supabase/tests.
--
-- RLS sigue siendo el control de autorización. Este archivo sólo reduce la
-- superficie de PostgREST y retira privilegios estructurales que la app no usa.

-- ---------------------------------------------------------------------------
-- 1. Privilegios estructurales heredados del ACL por defecto.
--    TRUNCATE no pasa por RLS; REFERENCES/TRIGGER no los usa el cliente.
-- ---------------------------------------------------------------------------
revoke truncate, references, trigger
  on all tables in schema public
  from anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. Tablas que el cliente sólo lee. Las escriben triggers SECURITY DEFINER
--    o funciones del servidor; el cliente no tiene INSERT/UPDATE/DELETE.
-- ---------------------------------------------------------------------------
-- activity_log: lo escribe log_project_activity() (SECURITY DEFINER).
-- garden_progress_events: lo escriben record_garden_progress() y
--   refresh_project_progress() (SECURITY DEFINER).
-- project_progress: lo escribe refresh_project_progress() (SECURITY DEFINER).
revoke insert, update, delete
  on public.activity_log,
     public.garden_progress_events,
     public.project_progress
  from authenticated;

-- invoices no tiene pantalla ni repositorio Flutter. Su limpieza la hace
-- cleanup_transaction_before_delete()/cleanup_project_before_delete().
-- Se conserva SELECT para consultas de sólo lectura y se recuperará DML
-- cuando exista la funcionalidad.
revoke insert, update, delete on public.invoices from authenticated;

-- ---------------------------------------------------------------------------
-- 3. Metadatos de Storage.
--    Flutter inserta la fila y la lee; no la actualiza ni la borra. El borrado
--    llega por ON DELETE CASCADE desde tasks/occurrences/transactions/projects.
-- ---------------------------------------------------------------------------
revoke update, delete on public.files from authenticated;

-- ---------------------------------------------------------------------------
-- 4. Operaciones no usadas por el cliente.
-- ---------------------------------------------------------------------------
-- cost_distributions: se inserta y se borra, nunca se actualiza (saveDistribution
--   borra y vuelve a insertar).
-- task_comments: se insertan y se leen; no hay edición ni borrado en la UI.
-- external_tools: se crean, se listan y se borran; no hay edición en la UI.
revoke update on public.cost_distributions from authenticated;
revoke update, delete on public.task_comments from authenticated;
revoke update on public.external_tools from authenticated;

-- notifications: el cliente sólo lee, marca como leída y borra. No inserta.
revoke insert on public.notifications from authenticated;

-- ---------------------------------------------------------------------------
-- 5. RPC de progreso.
--    Sólo la llama touch_project_progress(), que es SECURITY DEFINER y corre
--    como la propietaria (postgres). Ningún cliente ni función SECURITY INVOKER
--    necesita EXECUTE. Se retira también de PUBLIC para que anon no la alcance.
-- ---------------------------------------------------------------------------
revoke execute on function public.refresh_project_progress(uuid)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 6. Privilegios predeterminados para tablas futuras creadas por migraciones
--    (rol postgres). El ACL de postgres ya no concede DML, pero sí concedía
--    TRUNCATE/REFERENCES/TRIGGER; se retiran también para nuevas tablas.
--    Nota: el ACL por defecto de supabase_admin es independiente y se audita
--    en la documentación; no se puede alterar desde postgres sin ser su owner.
-- ---------------------------------------------------------------------------
alter default privileges in schema public
  revoke truncate, references, trigger on tables from anon, authenticated;
alter default privileges in schema public
  revoke insert, update, delete on tables from anon, authenticated;
