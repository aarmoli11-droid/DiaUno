-- Ejecución programada del worker de limpieza de Storage.
--
-- Se usa el mecanismo oficial de Supabase: pg_cron + pg_net. La función lee la
-- URL y el token desde Vault; los secretos NO se escriben en la migración.
--
-- Configuración por entorno (una sola vez, fuera de Git):
--   select vault.create_secret(
--     'https://<project-ref>.supabase.co/functions/v1/storage-cleanup',
--     'storage_cleanup_url');
--   select vault.create_secret('<service_role_key>', 'storage_cleanup_token');
--
-- El token debe ser la service_role key del MISMO entorno. El worker valida
-- que el JWT tenga rol service_role. Nunca se inyecta en Flutter.

create extension if not exists pg_net;

do $$
begin
  if not exists (select 1 from pg_extension where extname = 'pg_cron') then
    create extension pg_cron;
  end if;
exception when others then
  raise warning 'No se pudo crear pg_cron: %', sqlerrm;
end $$;

create or replace function public.dispatch_storage_cleanup()
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_url text;
  v_token text;
begin
  select decrypted_secret into v_url
    from vault.decrypted_secrets
   where name = 'storage_cleanup_url';
  select decrypted_secret into v_token
    from vault.decrypted_secrets
   where name = 'storage_cleanup_token';

  if coalesce(v_url, '') = '' or coalesce(v_token, '') = '' then
    raise warning 'storage cleanup: faltan los secretos storage_cleanup_url/storage_cleanup_token';
    return;
  end if;

  perform net.http_post(
    url := v_url,
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'Authorization', 'Bearer ' || v_token
    ),
    body := '{}'::jsonb,
    timeout_milliseconds := 20000
  );
end;
$$;

revoke all on function public.dispatch_storage_cleanup()
  from public, anon, authenticated;

-- El schedule sólo se crea si pg_cron está realmente disponible. Si no lo está,
-- la migración sigue siendo válida y el worker puede invocarse manualmente.
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    begin
      perform cron.unschedule('storage-cleanup-every-5-minutes');
    exception when others then
      null;
    end;
    perform cron.schedule(
      'storage-cleanup-every-5-minutes',
      '*/5 * * * *',
      'select public.dispatch_storage_cleanup();'
    );
  else
    raise warning 'pg_cron no disponible: el worker deberá invocarse manualmente';
  end if;
end $$;
