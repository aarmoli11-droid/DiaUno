# DíaUno — Preproducción: estado, cambios y verificaciones

Fecha: 2026-12-05 (actualizado el 2026-12-06; revisado el 2026-12-09)
Estado: **preproducción remota creada, migrada, probada y publicada como Firebase Preview. El 2026-12-06 se publicó la rama `fix/preproduction-tools-and-auth` y un nuevo Preview; ver §14. Producción sin cambios.**

Proyecto de preproducción: `lschrymrgovuwmvxnnuu` (organización `DiaUno`, `us-east-1`, plan gratuito, PostgreSQL 17).
Proyecto de producción: `lqxhlsprrgmnosoneggh` — **no se ha modificado**.
Preview: `https://flutter1-b1fc8--visual-fixes-bpgbztmr.web.app` (canal `visual-fixes`, expira el 2026-12-13).

---

## 1. Resumen ejecutivo

| Área | Estado |
| --- | --- |
| Proyecto Supabase de preproducción | Creado y activo: `lschrymrgovuwmvxnnuu`, aislado de producción |
| Migraciones | 17/17 aplicadas y verificadas en preprod (incluida `20261206000000_external_tools_update.sql`); 19 tablas con RLS |
| Endurecimiento de privilegios | Aplicado en preprod; `anon` sin privilegios de tabla en `public` |
| Limpieza física de Storage | Cola + trigger + worker + Vault + `pg_cron`/`pg_net`; E2E remoto en verde |
| Auth | registro, login, recuperación y cambio de contraseña probados; Google OAuth desactivado |
| `.env.preprod.local` | Relleno con URL y claves públicas de preprod; ignorado por Git |
| Build de preproducción | `doctor` y `build` en verde; bundle con `lschrymrgovuwmvxnnuu` y sin producción |
| Firebase Preview | Canal `visual-fixes` publicado para `flutter1-b1fc8`, expiración 7 días |
| Verificación en navegador | 20 comprobaciones superadas; 10/10 solicitudes Supabase al ref de preprod |
| Limpieza de datos sintéticos | 0 usuarios, 0 perfiles, 0 proyectos, 0 trabajos y 0 objetos de prueba |
| Producción | Intacta; sin `firebase deploy`, sin `db push` y sin cambios de configuración |

**Dictamen:** la preproducción está lista para revisión funcional en el canal Preview. La promoción a producción sigue requiriendo autorización expresa y un despliegue separado (fuera del alcance de este trabajo).

---

## 2. Aislamiento de entornos

| Elemento | Producción | Preproducción |
| --- | --- | --- |
| Proyecto Supabase | `lqxhlsprrgmnosoneggh` | `lschrymrgovuwmvxnnuu` |
| Organización | VibeShopping (`xerweemrzqhdlmfaugwx`) | DiaUno (`bxdxsvatwcduuydfdomc`) |
| Enlace del repo principal | `supabase/.temp/project-ref` = `lqxhlsprrgmnosoneggh` | — |
| Workspace temporal | — | `...\DiaUno\preprod-workspace\supabase\.temp\project-ref` = `lschrymrgovuwmvxnnuu` |
| Perfil CLI | `Supabase CLI:supabase` | `Supabase CLI:diauno-preprod` (YAML `diauno-preprod.yaml`) |
| Archivo de entorno | `.env.local` (intacto) | `.env.preprod.local` (ignorado por Git) |
| Firebase | Hosting live `flutter1-b1fc8.web.app` (sin cambios) | Canal Preview `visual-fixes` |

Reglas respetadas:

- Ningún comando de escritura se ejecutó contra producción: ni `db push`, ni despliegue de funciones, ni cambios de Auth/Storage/Vault.
- Las credenciales de producción no se usaron para preproducción ni se copiaron a `.env.preprod.local`.
- El token de gestión y las claves de servicio nunca se imprimieron, registraron en Git ni se inyectaron en Flutter.
- El push de migraciones se hizo desde un workspace temporal enlazado a preprod; el repo principal conserva su enlace a producción.

---

## 3. Migraciones y esquema remoto

Comando aplicado (desde el workspace temporal):

```powershell
supabase --profile <diauno-preprod.yaml> --workdir <preprod-workspace> db push --linked
```

Resultado: **17/17 migraciones aplicadas y alineadas** (incluida `20261206000000_external_tools_update.sql`), exit 0. Verificación posterior en preprod (confirmación registrada previamente; no se reaplicó desde este workspace):

| Comprobación | Resultado |
| --- | --- |
| Tablas en `public` | 19 |
| Tablas con RLS | 19/19 |
| Buckets | `task-evidence`, `finance-receipts`, `avatars` |
| Políticas de Storage | Lectura/escritura por propietario y ocurrencia; sin cambios respecto de lo aprobado |
| Extensiones | `pg_cron 1.6.4`, `pg_net 0.20.4`, `pgcrypto 1.3`, `supabase_vault 0.3.2` |
| `anon` en tablas de `public` | Sin privilegios de tabla |
| `profiles.email` | Sin `SELECT` ni `UPDATE` |

La política de lectura de `task-evidence` se mantiene sin cambios por instrucción expresa: exige que el primer segmento de la ruta sea el `auth.uid()` del solicitante, además de `can_read_occurrence(...)`. Consecuencia conocida y pendiente de decisión: **un colaborador no puede leer evidencias subidas por otro usuario**, aunque participe en la tarea.

---

## 4. Limpieza física de Storage

### Diseño en preproducción

- Cola `public.storage_cleanup_jobs` con RLS y sin políticas para `anon`/`authenticated`; `service_role` sólo tiene `SELECT`.
- Trigger `BEFORE DELETE` en `public.files` que encola la ruta exacta en la misma transacción.
- `claim_storage_cleanup_jobs(limit)` con `FOR UPDATE SKIP LOCKED` y recuperación de trabajos abandonados.
- `finish_storage_cleanup_job(...)` sólo cierra trabajos en `processing`.
- Edge Function `storage-cleanup`:
  - autentica comparando en tiempo constante el token exacto contra `STORAGE_CLEANUP_TOKEN` (con respaldo en `SUPABASE_SERVICE_ROLE_KEY`);
  - **no exige el claim `role` del JWT**: en preprod la clave de servicio es una clave opaca `sb_secret_*`, no un JWT legacy;
  - verifica que no quede otra fila `files` con el mismo `bucket + storage_path`;
  - borra la ruta exacta; nunca lista ni borra prefijos; excluye `avatars`;
  - objeto ausente/404 = éxito idempotente; errores transitorios se reintentan con backoff; `still_referenced` pasa a `skipped` y se reencola al borrar la última referencia.
- El token de la función y el de Vault es el JWT legacy `service_role` de **preprod**. El gateway mantiene `verify_jwt` en su valor por defecto (`true`).

Nota: el comentario de `20261130000200_storage_cleanup_schedule.sql` sobre validar el rol del JWT es histórico; el worker desplegado ya no hace esa validación. No se editó una migración ya aplicada.

### Configuración remota

| Elemento | Estado |
| --- | --- |
| Edge Function | `storage-cleanup` desplegada en `lschrymrgovuwmvxnnuu` con `--use-api` (sin Docker) |
| Secreto de función | `STORAGE_CLEANUP_TOKEN` configurado y redespliegue correcto |
| Vault | `storage_cleanup_url` y `storage_cleanup_token` creados/actualizados sin duplicados |
| Cron | `storage-cleanup-every-5-minutes`, `*/5 * * * *`, usuario `postgres`, activo |
| `pg_net` | `dispatch_storage_cleanup()` verificado con `net._http_response`: HTTP 200, `timed_out=false` |
| Privilegios | `dispatch_storage_cleanup` sólo ejecutable por `postgres` |

### Prueba end-to-end remota

Script: `preprod-workspace/08-storage-e2e-preprod.ps1` (SQL por Management API, Storage por REST, sin Docker ni `psql` local). Resultado:

- El worker rechaza sin token, con token `anon` y con token inválido: **401** en los tres casos.
- Objetos sintéticos creados en los tres buckets.
- `target.txt` y `receipt.txt`: borrados.
- `missing.txt`: tratado como éxito idempotente.
- `shared.txt`: `skipped` por `still_referenced`; al borrar la segunda fila se reencoló y terminó en `done`.
- `avatar.png`: conservado.
- Ruta hermana `cleanup-test/dir/sibling.txt`: conservada (sin borrado por prefijo).
- Resultado del worker: `claimed=4`, `done=3`, `retry=0`, `failed=0`, `skipped=1`; segunda pasada `claimed=1`, `done=1`.
- Limpieza verificada: 0 trabajos, 0 filas `files` y 0 objetos bajo `cleanup-test/`; cron restaurado.

---

## 5. Auth de preproducción

Configuración aplicada por Management API:

| Campo | Valor |
| --- | --- |
| `site_url` | `https://flutter1-b1fc8--visual-fixes-bpgbztmr.web.app` |
| `uri_allow_list` | URL del canal, `/**` y `diauno://auth/recovery` |
| `disable_signup` | `false` |
| `external_email_enabled` | `true` |
| `external_google_enabled` | `false` |
| `mailer_autoconfirm` | `false` (restaurado tras las pruebas) |

Pruebas con usuario sintético (script `12-auth-e2e.ps1`, sin imprimir tokens):

1. Registro aceptado y usuario devuelto.
2. Confirmación de correo aplicada para el usuario sintético (no hay buzón real).
3. Login con la contraseña del registro: HTTP 200.
4. Solicitud de recuperación: HTTP 200.
5. Enlace/OTP de recuperación generado por admin y verificado: HTTP 200.
6. Cambio de contraseña y login con la nueva contraseña: HTTP 200.
7. Usuario eliminado al finalizar; `mailer_autoconfirm` restaurado a `false`.

Advertencias:

- La instancia usa el remitente de correo integrado de Supabase, con límites bajos (se observó HTTP 429 en una ejecución). Para un uso real de registro/recuperación hay que configurar SMTP propio.
- Google OAuth sigue **desactivado** y no se muestra el botón en la app. El código conserva el flujo detrás de `ENABLE_GOOGLE_OAUTH=false`.

---

## 6. Entorno local y build de preproducción

`.env.preprod.local` contiene únicamente valores públicos de preprod:

- `DIAUNO_ENVIRONMENT=preprod`
- `SUPABASE_URL=https://lschrymrgovuwmvxnnuu.supabase.co`
- `SUPABASE_ANON_KEY` (JWT legacy `anon`)
- `SUPABASE_PUBLISHABLE_KEY` (`sb_publishable_*`)
- `SUPABASE_PROJECT_REF=lschrymrgovuwmvxnnuu`
- `ENABLE_GOOGLE_OAUTH=false`

Está excluido por `.gitignore` (`.env.*`); verificado con `git check-ignore`.

Validaciones:

```powershell
.\diauno.ps1 doctor -EnvFile .env.preprod.local   # verde
.\diauno.ps1 build  -EnvFile .env.preprod.local   # verde, 14 archivos
```

Auditoría del bundle:

- Refs de Supabase encontradas: sólo `lschrymrgovuwmvxnnuu`.
- `lqxhlsprrgmnosoneggh` (producción): ausente.
- Literal `service_role`: ausente.
- `sb_secret_`: sólo aparece como constante interna de la librería; el script lo avisa y comprueba que no haya valores secretos reales.

`diauno.ps1` se ajustó para leer del resultado de Firebase la URL real del canal, que incluye un sufijo aleatorio (`...--visual-fixes-bpgbztmr.web.app`) en lugar de reconstruirla.

---

## 7. Firebase Preview

```powershell
.\diauno.ps1 preview -EnvFile .env.preprod.local
# equivale a:
firebase hosting:channel:deploy visual-fixes --project flutter1-b1fc8 --expires 7d
```

Resultado:

- Proyecto: `flutter1-b1fc8`.
- Canal: `visual-fixes`.
- URL: **https://flutter1-b1fc8--visual-fixes-bpgbztmr.web.app**
- Publicado: 2026-12-05 14:04:43.
- Expira: 2026-12-12 14:04:28.
- Hosting live: sin cambios (última publicación 2026-11-24).
- No se ejecutó `firebase deploy` ni se promovió nada a live.

---

## 8. Verificación en navegador

Script: `preprod-workspace/browser-e2e/verify-preview.js` (Chrome real mediante Playwright, usuario sintético confirmado, sin Docker).

Evidencia: `preprod-workspace/logs/preview-browser-2026-12-05T20-14-14-527Z.json` y capturas `preview-welcome.png`, `preview-login.png`, `preview-home.png`, `preview-finance.png`.

Comprobaciones superadas (20/20):

- La app carga con HTTP 200 y redirige a `/#/auth/welcome` sin sesión; título `DíaUno`.
- La bienvenida ofrece «Crear cuenta» e «Iniciar sesión» y **no** ofrece «Continuar con Google».
- El login por interfaz con el usuario sintético llega a `/#/home`; se muestra el progreso del día y «Nueva tarea».
- Navegación interna a `/#/finance` y `/#/agenda`.
- **10 solicitudes a Supabase, todas a `lschrymrgovuwmvxnnuu.supabase.co`**:
  - `POST /auth/v1/token`
  - `GET /rest/v1/projects`
  - `GET /rest/v1/task_occurrences`
  - `GET /rest/v1/events`
  - `GET /rest/v1/subscriptions`
  - `GET /rest/v1/garden_progress_events`
  - `GET /rest/v1/transactions`
- Todas las respuestas de Supabase: HTTP 200; sin 5xx.
- Ninguna solicitud menciona `lqxhlsprrgmnosoneggh`.
- Sin errores de consola y sin ventanas externas.

**Aislamiento confirmado desde el navegador:** la preproducción publicada sólo habla con su propio proyecto Supabase.

---

## 9. Limpieza de datos sintéticos

Tras la verificación de navegador:

| Dato | Restante |
| --- | --- |
| Usuarios de Auth | 0 |
| Perfiles | 0 |
| Proyectos | 0 |
| Trabajos de limpieza | 0 |
| Filas `files` de prueba | 0 |
| Objetos bajo `cleanup-test/` | 0 en los tres buckets |

El usuario sintético se eliminó por la API de administración y se comprobó por SQL que no quedaran usuarios, perfiles ni trabajos. No se borró ningún objeto real ni se modificó la visibilidad de `task-evidence`.

---

## 10. Verificación final consolidada

| Comprobación | Resultado |
| --- | --- |
| Migraciones registradas | 17 |
| Tablas en `public` | 19 |
| Tablas con RLS | 19/19 |
| Buckets | 3 |
| Cron de limpieza activo | 1 |
| Secretos de Vault | 2 |
| Usuarios / perfiles / proyectos | 0 / 0 / 0 |
| `supabase/.temp/project-ref` del repo | `lqxhlsprrgmnosoneggh` (producción intacta) |
| `project-ref` del workspace preprod | `lschrymrgovuwmvxnnuu` |
| `.env.preprod.local` ignorado por Git | Sí |
| `flutter analyze` | Sin issues |
| `flutter test -r compact` | `+134 ~1`, exit 0 |
| `git diff --check` | Sin errores (sólo avisos LF/CRLF) |
| HEAD | `03284845ae3bd76a77d45cf9ae16ebd6da028369` |
| Commit / push | No realizados |

---

## 11. Riesgos y pendientes

| Riesgo / pendiente | Severidad | Estado / mitigación |
| --- | --- | --- |
| Colaboradores no leen evidencias de otros | Media | Decisión pendiente; la política no se tocó por instrucción expresa |
| Sin SMTP propio; límites del remitente integrado | Media | Afecta registro/recuperación reales; configurar SMTP antes de uso amplio |
| El Preview expira el 2026-12-12 y la URL cambiará al republicar | Media | Reconfigurar `site_url`/`uri_allow_list` de Auth con la nueva URL o usar un dominio estable |
| Google OAuth sin configurar | Baja | Desactivado; botón oculto; el flujo queda tras `ENABLE_GOOGLE_OAUTH` |
| `service_role` legacy usado como token de la función/Vault | Media | Rotar y actualizar Vault + secreto de función cuando se migre a claves nuevas |
| ACL de `supabase_admin` permite DML en tablas creadas desde dashboard | Media | Crear tablas sólo por migraciones y auditar DDL manual |
| `MAINTAIN` para `anon`/`authenticated` en PostgreSQL 17 | Baja | No invocable desde PostgREST |
| Búsqueda de tareas usaba `tasks.id` en vez de `task_occurrences.id` | Media | Corregido en código (`search_repository.dart`) y cubierto con pruebas unitarias; pendiente validar en Preview/preprod tras publicar |
| Preview publicado con claves públicas de preprod | Baja | Son claves públicas; las claves secretas no están en el bundle |

---

## 12. Criterios de promoción a producción (no ejecutados)

1. Revisión funcional del canal Preview por el equipo.
2. Decisión sobre la política de lectura de `task-evidence` para colaboradores.
3. Configuración de SMTP y URLs definitivas; reconfigurar Auth si cambia la URL.
4. Repetir `doctor`/`build` con `.env.local` y verificar el bundle de producción.
5. Autorización expresa para `.\diauno.ps1 deploy` y para el `db push` de producción.
6. Verificación en navegador del dominio live y limpieza de datos de prueba.

---

## 13. Conclusión

La preproducción remota está creada y verificada de extremo a extremo: esquema y RLS aplicados, limpieza de Storage operativa con Vault y cron, Auth probado sin Google, bundle aislado, Preview publicado y navegador confirmando que **sólo** se usa `lschrymrgovuwmvxnnuu`.

Producción permanece intacta. No se ha hecho commit, push ni despliegue a live. La siguiente decisión es funcional (revisión del Preview y política de evidencias), no técnica.

---

## 14. Entrega del 2026-12-06

### Rama y commits

Rama publicada: `fix/preproduction-tools-and-auth` (push sin `--force`; sin workflows de CI/CD en el repositorio que puedan desplegar a producción).

| Commit | Contenido |
| --- | --- |
| `e37d7e8` | Grants y pruebas SQL; migración `20261206000000_external_tools_update.sql` (aplicada posteriormente en preprod y verificada). |
| `2c65a4e` | Redirect web de Auth y mensajes de recuperación precisos. |
| `099ad06` | Formularios adaptables y edición/borrado de herramientas en Flutter. |
| `1cb9d12` | Edición atómica de tareas y borrado de ocurrencias. |
| `9238319` | Errores seguros, router y contraste del tema. |
| `9743764` | Script `diauno.ps1 preview`, documentación y `.gitignore`. |
| `b055f39` | Pruebas de `ToolUrl`, herramientas y maquetación adaptable. |

### Pruebas locales

| Comprobación | Resultado |
| --- | --- |
| `flutter analyze` | Sin incidencias |
| `flutter test -r compact` | `+157 ~1`, exit 0 (la omitida es `supabase_live_test.dart`, requiere `.env.local`) |
| `git diff --check` | Sin errores |

### Preview publicado

- URL: `https://flutter1-b1fc8--visual-fixes-bpgbztmr.web.app`
- Canal: `visual-fixes`, expira el **2026-12-13** (7 días).
- `index.html`, `flutter_bootstrap.js`, `main.dart.js`, `manifest.json` y `version.json` responden HTTP 200.
- El `main.dart.js` desplegado contiene `lschrymrgovuwmvxnnuu`, no contiene `lqxhlsprrgmnosoneggh`, `service_role` ni `sb_secret_*`.
- `/#/auth/welcome`, `/#/auth/login` y `/#/auth/register` renderizan sus textos y campos.
- Rutas protegidas (`/#/home`, `/#/projects`, `/#/tasks/new`, `/#/settings`) redirigen a `/#/auth/welcome` sin sesión.
- Sin excepciones, errores de consola ni peticiones fallidas; ninguna petición a producción.
- `auth/v1/settings` de preprod responde 200 con la clave pública del entorno.
- Hosting live sigue en su release del 2026-11-25: **producción intacta**.

### Estado de la migración `20261206000000_external_tools_update.sql` en preprod

Verificación previa: la migración `20261206000000_external_tools_update.sql` figura como **aplicada** en preproducción `lschrymrgovuwmvxnnuu` (17/17 migraciones registradas y alineadas). `public.external_tools` tiene grant `UPDATE` para `authenticated`; RLS sigue habilitada (`enabled=true`, `forced=false`); la política `tools_update` permite `owner/admin/collaborator` y no incluye `viewer`; las demás políticas/grants de `external_tools` se verificaron sin cambios. No se reaplicó la migración ni se ejecutó `db push`.

Instrucción de seguridad vigente: no ejecutar migraciones desde el repo principal enlazado a producción (`supabase/.temp/project-ref` = `lqxhlsprrgmnosoneggh`). Cualquier operación de migración sobre preprod debe hacerse desde un workspace/perfil aislado y con autorización explícita. Producción permanece intacta.

### Otros pendientes

- SMTP propio y límites del remitente integrado: siguen afectando registro/recuperación reales.
- La URL del Preview ya está en `site_url`/`uri_allow_list`; al expirar el canal habrá que revisar la nueva URL.
- No se han modificado usuarios, contraseñas, RLS, Storage ni Hosting Live.

### Actualización 2026-12-09 (esta rama, sin deploy)

- Se corrigió la búsqueda de tareas: se mantiene la consulta de `tasks` y se resuelve el `occurrence_id` en `task_occurrences` (una sola ocurrencia por tarea); el destino navega a `/tasks/{occurrence_id}`, el identificador que espera el router/detalle. Antes se usaba `tasks.id`, lo que producía una ruta inexistente.
- Se agregó `test/unit/search_repository_test.dart` cubriendo tarea individual, tarea de proyecto (destino de ocurrencia, no pestaña del proyecto), tarea recurrente (elección de la primera ocurrencia abierta), serie con todas las ocurrencias cerradas, tarea sin ocurrencias accesibles y no regresión de proyectos/eventos/suscripciones.
- Validación local: `flutter analyze` sin incidencias; `flutter test -r compact` con `+163 ~1`, exit 0 (la omitida es `supabase_live_test.dart`, requiere `.env.local`); prueba específica de búsqueda 6/6 en verde.
- No se ejecutaron migraciones ni cambios de base de datos, configuración de producción/preproducción, commit, push o deploy. El repo principal sigue enlazado a producción (`lqxhlsprrgmnosoneggh`).
