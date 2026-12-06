-- La app permite editar herramientas externas desde este cambio.
--
-- `20261130000000_least_privilege_hardening.sql` retiró UPDATE a
-- `authenticated` porque en ese momento no existía edición en la UI. Se
-- restaura únicamente esa operación; las políticas `tools_update` siguen
-- limitando quién puede editar (owner, admin o collaborator) y RLS sigue
-- siendo el control de autorización.
--
-- No se toca ningún otro privilegio ni se usa service_role.

grant update on public.external_tools to authenticated;
