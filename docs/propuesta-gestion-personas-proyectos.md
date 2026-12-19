# DíaUno — Propuesta: gestión de personas y permisos por proyecto

Fecha: 2026-12-19 (actualizada con las decisiones aprobadas de colaboración)
Rama: `fix/preproduction-tools-and-auth`
Estado: **Propuesta funcional y técnica actualizada, no implementada.** No crea migraciones, RPC, tablas, políticas ni pantallas. La pestaña «Personas» de `ProjectDetailScreen` permanece congelada con su estado informativo y sin consultar repositorios ni proveedores de miembros. Tampoco se definen precios, planes comerciales ni límites numéricos concretos.

Referencias obligadas:

- `docs/modelo-colaboracion-y-permisos.md`: referencia conjunta de autorización, independencia entre proyectos y suscripciones, matrices de roles, escenarios, auditoría de riesgos y plan de fases.
- `docs/propuesta-suscripciones-compartidas.md`: propuesta del sistema independiente de suscripciones compartidas, repartos por periodo, pagos al proveedor y aportes.
- `docs/propuesta-notificaciones-y-recordatorios.md`: referencia del sistema general de Notificaciones, recordatorios y preferencias personales.
- `docs/preproduccion.md`: contexto documentado de preproducción (no verificado en esta tarea).

Leyenda: **[Aprobado]**, **[Recomendación técnica]**, **[Pendiente]**, **[No implementado]**.

Hechos verificados en código y migraciones locales. El estado de una base remota (preproducción o producción) no se comprobó y no se infiere de las migraciones locales.

---

## 1. Resumen ejecutivo

DíaUno ya dispone de una base de autorización por proyecto en PostgreSQL: tabla `public.project_members` con cuatro roles (`owner`, `admin`, `collaborator`, `viewer`), helpers `has_project_role`, `can_read_project` y `shares_project_with`, y políticas RLS por tabla. Sin embargo:

- No existe un modelo de **invitaciones** con ciclo de vida (pendiente, aceptada, vencida, revocada).
- El cliente puede escribir directamente en `project_members` (`upsert` en `ProjectsRepository.addMember`, además de `updateMemberRole` y `removeMember`), añadiendo a cualquier UUID de usuario sin consentimiento ni invitación.
- No hay **planes ni límites** de aplicación en el esquema (el plan de Supabase es del proveedor de infraestructura, no un plan de DíaUno).
- La pestaña «Personas» está temporalmente en modo informativo congelado y no debe reactivarse hasta resolver estos puntos.
- La aprobación de esta actualización fija la **independencia** entre la membresía de un proyecto y la participación en una suscripción compartida: pertenecer a un proyecto no concede acceso a suscripciones, y la relación suscripción-proyecto solo distribuye y presenta costos.

La propuesta define:

1. Un flujo de **invitación con consentimiento** para cuentas existentes y nuevas, con estados `pending`, `accepted`, `expired` y `revoked`.
2. Operaciones de servidor **atómicas** (RPC conceptuales) que sustituyen las escrituras directas del cliente.
3. La **matriz funcional aprobada** de permisos por rol de proyecto, alineada con las brechas que deben cerrarse en RLS y UI.
4. La **separación respecto al sistema de suscripciones compartidas**, que tiene matriz, roles, invitaciones y RLS propias (`docs/modelo-colaboracion-y-permisos.md` §1–§4).
5. Reglas de **salida/eliminación** de invitaciones, membresías, cuentas y proyectos, protegiendo finanzas e historial sin borrados ni reasignaciones silenciosas.
6. Un modelo de **planes y límites sin precios ni cifras inventadas**, ubicado en una fase posterior condicional y separado de lo ya aprobado.
7. Las **pantallas necesarias** para operar todo lo anterior en móvil y escritorio, claro y oscuro, activables solo tras validar backend, RLS y pruebas.

El plan integrador de diez fases más la fase posterior comercial está en `docs/modelo-colaboracion-y-permisos.md` §9; las fases aplicables a esta propuesta se resumen en §16.

---

## 2. Situación actual verificada

### 2.1 Esquema y roles existentes

| Elemento | Hecho actual |
| --- | --- |
| `public.projects` | `owner_id`, `created_by`, `updated_by`, `status` (`active`, `paused`, `completed`, `archived`), `updated_at`. Al insertar un proyecto, el trigger `projects_owner_membership` crea la membresía `owner`. |
| `public.project_members` | Clave primaria `(project_id, user_id)`, `role` con `check` en `('owner','admin','collaborator','viewer')`, `invited_by` referencia `auth.users(id)` (sin acción `ON DELETE`), `created_at`. |
| `sync_project_owner_change()` | Al transferir `projects.owner_id`, inserta/actualiza la membresía del nuevo owner y ajusta la anterior. |
| `guard_project_owner_change()` | Solo el `owner` actual puede cambiar `owner_id` (comprobado en el trigger). |
| Helpers | `is_project_owner(project_id)`, `has_project_role(project_id, roles[])`, `can_read_project(project_id)`, `shares_project_with(user_id)`. Todos `SECURITY DEFINER` con `search_path` fijado y `EXECUTE` para `authenticated`. |
| `public.profiles` | Grants columnales para `authenticated`: solo `id`, `display_name`, `avatar_url`. El correo se lee únicamente en el perfil propio mediante `get_my_profile()`; `authenticated` no tiene `SELECT` sobre `email`. |
| `search_profiles(query)` | RPC `SECURITY DEFINER` que devuelve `id` y `display_name` de como máximo 20 perfiles que coincidan por nombre visible, excluyendo al propio usuario. No devuelve correo. |
| `public.notifications` | Solo el usuario destinatario puede leer/actualizar/borrar; `INSERT` fue revocado al cliente (lo escriben funciones/triggers de servidor). |
| `public.activity_log` | Escritura solo mediante triggers `SECURITY DEFINER`; lectura para miembros del proyecto. |
| `public.subscriptions`, `transactions`, `cost_distributions` | Ver `docs/propuesta-suscripciones-compartidas.md` y la auditoría conjunta en `docs/modelo-colaboracion-y-permisos.md` §8. Hoy el propietario del gasto es `owner_id` y la RLS permite a los miembros del proyecto leer suscripciones, movimientos y facturas enlazados por `project_id` (`can_read_project`), además de derivar lectura de `cost_distributions` desde la membresía del proyecto. **Esa lectura heredada contradice la regla aprobada de independencia** y deberá rediseñarse en la fase de permisos de suscripciones, sin que esta propuesta la denomine corregida. |
| Tablas de planes/invitaciones/colaboración | **No existen** tablas de planes, suscripciones SaaS, límites ni invitaciones/tokens de proyecto. Tampoco existen `subscription_memberships`, `subscription_invitations`, `subscription_projects` ni entidades de periodos/aportes (ver `docs/modelo-colaboracion-y-permisos.md` §7). |
| Correo y rutas de invitación | **No implementado.** No existe proveedor de correo en el repositorio (la única Edge Function es `storage-cleanup`); `app_router.dart` no tiene ruta `/invitations/:token` y `authGuardRedirect` pierde el destino original. La configuración local `supabase/config.toml` tiene `enable_confirmations = false` (hecho local; el estado remoto no se comprobó). |

### 2.2 RLS actual de miembros y proyectos

- `projects_select`: `owner_id = auth.uid()` o `can_read_project(id)` (cualquier miembro).
- `projects_insert`: `owner_id = auth.uid()`.
- `projects_update`: usando y con check `is_project_owner(id)` o `has_project_role(id, ['owner','admin'])`.
- `projects_delete`: solo `owner_id = auth.uid()`.
- `members_select`: fila propia, owner del proyecto, o `can_read_project(project_id)` (cualquier miembro ve la lista).
- `members_insert`: owner (`is_project_owner`) o admin (`has_project_role(['admin'])`) con `role <> 'owner'`.
- `members_update`: usando owner/admin; con check owner o admin sin poder asignar `owner` ni modificar la fila del owner actual.
- `members_delete`: owner/admin, sin poder borrar al owner.
- Privilegios de tabla: `20261129000000_authenticated_table_grants.sql` concede `SELECT/INSERT/UPDATE/DELETE` en `project_members` a `authenticated`; la autorización descansa en RLS.

### 2.3 Código Flutter actual

- `lib/features/projects/data/projects_repository.dart` expone `listMembers`, `addMember` (hace `upsert` directo con `invited_by`), `updateMemberRole` y `removeMember`.
- `lib/features/projects/application/projects_controller.dart` expone `projectMembersProvider` y acciones `addMember`, `updateMemberRole`, `removeMember`; los providers se invalidan tras cada acción.
- `lib/features/projects/presentation/projects_screens.dart`: la pestaña «Personas» es `_MembersTab` estática, muestra icono `groups_outlined`, título «Personas» y el mensaje exacto de próxima disponibilidad. No consulta `projectMembersProvider` ni ofrece invitaciones, roles o acciones administrativas. El resto de pestañas (Tareas, Herramientas, Actividad) sigue operativo.
- `lib/features/projects/domain/project.dart`: `ProjectRole { owner, admin, collaborator, viewer }`, `canEdit` (owner/admin), `canWriteTasks` (owner/admin/collaborator), `Project.myRole`.

### 2.4 Brechas detectadas

1. No hay invitaciones: `addMember` añade a un usuario existente directamente, sin aceptar ni notificar, y sin comprobar si ya pertenece o si hay una invitación previa.
2. Un admin/owner puede añadir por UUID a cualquier cuenta sin consentimiento; no existe flujo para cuentas nuevas.
3. No se informa al invitado ni se puede revocar una invitación pendiente (porque no existe).
4. No hay control de límites/planes por proyecto o cuenta.
5. El borrado de una membresía no prevé dependencias financieras (gastos, suscripciones o distribuciones a nombre de la persona) ni la propiedad de proyectos.
6. Las políticas de `project_members` permiten escritura directa desde PostgREST aunque la UI esté congelada; `authenticated` conserva `SELECT/INSERT/UPDATE/DELETE` en la tabla porque el endurecimiento de privilegios no revocó su DML.
7. No existe invitación ni aceptación verificable: no hay `project_invitations`, RPC de aceptación, ruta profunda ni retorno tras autenticación.
8. La UI de detalle muestra acciones de edición/nueva tarea sin condicionar por rol y el borrado comprueba solo `owner_id` en el cliente; ocultar o no ocultar botones no sustituye la autorización de servidor, que además está incompleta en la gestión de miembros.
9. Aunque la matriz aprobada atribuye «Gestionar finanzas» del proyecto a Owner/Admin, la RLS financiera actual solo permite escribir al `owner_id` de cada suscripción/movimiento y al propietario del origen de los repartos. Cómo se ejerce esa capacidad sin invadir suscripciones ajenas queda pendiente de definición y diseño.
10. La lectura actual de suscripciones/movimientos/facturas por membresía de proyecto no respeta la independencia aprobada y deberá sustituirse por autorización propia de suscripción más exposición acotada de la participación económica autorizada.

---

## 3. Conceptos y ciclo de vida

| Concepto | Definición |
| --- | --- |
| Cuenta | Registro en `auth.users` con sesión. |
| Perfil | Fila en `public.profiles` (`display_name`, `avatar_url`, preferencias); el correo solo es visible para el propio usuario. |
| Proyecto | Entidad propiedad de una cuenta (`projects.owner_id`). |
| Membresía | Fila en `project_members` con rol vigente. Solo existe tras aceptar una invitación o por ser owner. |
| Invitación | Oferta de unirse a un proyecto con un rol, con estado, vencimiento y token de aceptación. No concede acceso hasta aceptarse. |
| Invitante | `owner` o `admin` del proyecto que crea/revoca/reenvía la invitación. |
| Invitado | Cuenta existente identificada por `user_id` o correo normalizado, o cuenta nueva que se registra mediante enlace. |
| Participante de suscripción | Relación distinta de la membresía de proyecto (`subscription_memberships`), con rol propio (`owner`, `manager`, `participant`, `reader`). No se crea, modifica ni elimina desde el flujo de Personas del proyecto. |

Regla base: **ser invitado no otorga acceso**. El acceso efectivo nace solo cuando la invitación pasa a `accepted` y se crea la membresía en la misma transacción.

**[Aprobado]** Pertenecer a un proyecto y participar en una suscripción son relaciones independientes. Las invitaciones de ambos sistemas pueden compartir servicios técnicos de generación/hash de tokens, validación de identidad y entrega de enlaces, pero **no** comparten tablas de autorización ni mezclan roles de proyecto con roles de suscripción.

---

## 4. Matriz de roles y permisos

### 4.1 Matriz actual según RLS (verificada en migraciones)

Leyenda: `S` = sí; `N` = no; `parcial` = con condiciones; `servidor` = solo funciones/triggers de servidor.

| Acción | owner | admin | collaborator | viewer | Ajeno |
| --- | --- | --- | --- | --- | --- |
| Ver proyecto y su progreso | S | S | S | S | N |
| Editar / archivar proyecto | S | S | N | N | N |
| Eliminar proyecto | S | N | N | N | N |
| Transferir propiedad | S | N | N | N | N |
| Ver lista de miembros | S | S | S | S | N |
| Invitar / añadir miembro (hoy directo) | S (cualquier rol, incluso owner) | parcial (no owner) | N | N | N |
| Cambiar rol de miembro | S | parcial (no owner ni fila del owner) | N | N | N |
| Retirar miembro | S | parcial (no owner) | N | N | N |
| Ver tareas, ocurrencias y comentarios | S | S | S | S | N (salvo tareas personales propias) |
| Crear/editar tareas y ocurrencias | S | S | S | N | N |
| Eliminar tareas/ocurrencias | S | S | N | N | N |
| Crear comentarios | S | S | S | S (si la ocurrencia es visible) | N |
| Ver eventos del proyecto | S | S | S | S | N |
| Crear evento de proyecto | S | S | S | N | N |
| Editar/eliminar evento propio | S | S | S | S | — (solo dueño del evento) |
| Ver suscripciones/movimientos del proyecto | S | S | S | S | N |
| Crear suscripción/movimiento propio | S | S | S | S | N (solo como owner del gasto) |
| Editar/eliminar suscripción/movimiento ajeno del proyecto | N | N | N | N | N (solo `owner_id` del gasto) |
| Ver/crear/borrar distribuciones | Solo `owner_id` del gasto | N | N | N | N |
| Ver herramientas externas | S | S | S | S | N |
| Crear/editar herramientas | S | S | S | S | N |
| Eliminar herramientas | S | S | N | N | N |
| Ver tiempo del proyecto | S | S | S | S | N |
| Crear/editar/borrar tiempo | Solo `owner_id` del registro | N | N | N | N |
| Ver archivos/comprobantes del proyecto | S | S | S | S | N |
| Insertar archivo/comprobante | S (como propio) | S (como propio) | S (como propio) | S (como propio) | N |
| Borrar archivos | servidor (cascada + cola) | servidor | servidor | servidor | N |
| Ver actividad y jardín | S | S | S | S | N |
| Escribir actividad/jardín | servidor | servidor | servidor | servidor | N |
| Ver facturas | S | S | S | S | N |
| Crear/editar/borrar facturas | N (DML revocado) | N | N | N | N |
| Ver/editar notificaciones propias | — | — | — | — | Solo `user_id = auth.uid()` |

Notas sobre la matriz actual:

- `events_update`/`events_delete` usan `owner_id = auth.uid()`, por lo que un miembro del proyecto puede editar/borrar **solo sus propios eventos**, no los de otros, aunque sea admin del proyecto.
- `time_entries` y finanzas tienen lectura por membresía del proyecto, pero escritura exclusiva de `owner_id` del registro. Esto implica que un admin del proyecto no puede corregir un gasto o tiempo creado por otra persona.
- `task_comments` tiene política de borrado por autor, pero el privilegio `DELETE` fue revocado en el endurecimiento; hoy no se borran comentarios desde el cliente.

### 4.2 Matriz funcional aprobada de proyecto y responsabilidades de gestión

**[Aprobado]** Matriz funcional de proyecto (actualizada el 2026-12-19; ver `docs/modelo-colaboracion-y-permisos.md` §2.1):

| Permiso | Owner | Admin | Collaborator | Viewer |
| --- | --- | --- | --- | --- |
| Ver proyecto | Sí | Sí | Sí | Sí |
| Editar proyecto | Sí | Sí | No | No |
| Gestionar miembros | Sí | Sí | No | No |
| Crear y editar tareas | Sí | Sí | Sí | No |
| Eliminar proyecto | Sí | No | No | No |
| Transferir propiedad | Sí | No | No | No |
| Gestionar finanzas | Sí | Sí | No | No |

Reglas aprobadas:

- Solo **Owner** y **Admin** pueden invitar personas al proyecto.
- Las invitaciones requieren **aceptación explícita**.
- La lectura de información financiera está sujeta a las políticas de privacidad y a la autorización de cada recurso/suscripción.
- La autorización efectiva se aplica en el servidor; la UI no es un control de seguridad.
- «Gestionar finanzas» del proyecto no concede acceso automático a suscripciones de otros propietarios ni a suscripciones vinculadas: los detalles de cómo se ejerce esa capacidad respetando la autorización independiente de cada suscripción quedan **[Pendientes]** (`docs/modelo-colaboracion-y-permisos.md` §10.3).

Se conservan los cuatro roles existentes. Detalle operativo de la gestión de personas:

| Capacidad de gestión | owner | admin | collaborator | viewer |
| --- | --- | --- | --- | --- |
| Invitar a colaborador/viewer/admin | Sí | Sí | No | No |
| Invitar/asignar owner | Sí (o transferencia dedicada) | No | No | No |
| Revocar/reenviar invitación pendiente | Sí | Sí | No | No |
| Cambiar rol entre admin/collaborator/viewer | Sí | Sí (si no es owner ni la fila del owner) | No | No |
| Retirar miembro (no owner) | Sí | Sí | No | No |
| Transferir propiedad | Sí (flujo explícito) | No | No | No |
| Eliminar proyecto | Sí | No | No | No |

Reglas de seguridad que deben mantenerse (ya presentes en triggers/políticas):

- Un admin nunca puede autopromocionarse ni promover a otro a `owner` por la vía normal de cambio de rol.
- La fila del `owner` no puede modificarse ni borrarse por un admin.
- La transferencia de propiedad es una operación aparte; al completarse, ambos miembros se actualizan atómicamente y el proyecto conserva un único owner. El rol resultante del owner anterior está **[Pendiente]** de aprobación: el trigger local actual `sync_project_owner_change()` lo pasa siempre a `collaborator`.
- Un usuario siempre conserva al menos el acceso derivado de ser owner del proyecto (no se puede quedar sin membresía `owner`).
- La UI de detalle actual muestra «Editar» y nueva tarea sin condicionar por rol, y el borrado comprueba solo `owner_id` en cliente; estas brechas no se corrigen por documentarlas.

### 4.3 Independencia respecto a suscripciones compartidas

**[Aprobado]** La matriz de proyecto no se hereda hacia suscripciones ni la matriz de suscripción concede permisos de proyecto. Los seis escenarios aprobados (`docs/modelo-colaboracion-y-permisos.md` §4) son:

1. Miembro de proyecto sin participación en la suscripción vinculada: no accede a la suscripción.
2. Participante de suscripción sin pertenencia al proyecto relacionado: accede según su rol de suscripción.
3. Persona con ambas relaciones: conserva dos autorizaciones independientes.
4. Suscripción relacionada con varios proyectos: el costo se distribuye entre ellos sin duplicar el importe original en totales consolidados.
5. Salida del proyecto con participación vigente en la suscripción: no elimina ni altera la participación en la suscripción.
6. Salida de la suscripción con membresía vigente en el proyecto: conserva la membresía del proyecto y pierde acceso a la suscripción según la fecha efectiva.

La UI del proyecto solo puede mostrar la participación económica de un recurso compartido cuando la persona esté autorizada para ver ese dato; mostrarla no concede acceso a la suscripción completa ni a datos de otros participantes. El detalle y los pendientes de privacidad están en `docs/modelo-colaboracion-y-permisos.md` §3.3 y §6.

---

## 5. Invitaciones y cuentas

### 5.1 Dos caminos de invitación

1. **Cuenta existente**:
   - El invitante indica un correo (o elige una cuenta si el producto decide exponer búsqueda por nombre, con las cautelas de privacidad de §11).
   - El servidor normaliza el correo y lo resuelve contra `auth.users` dentro de una función `SECURITY DEFINER`; **nunca devuelve el correo de terceros al cliente**.
   - Se crea una invitación `pending` vinculada a `invitee_user_id` (o a correo normalizado) y se notifica en la aplicación mediante `notifications` (inserción de servidor).
   - El invitado acepta desde la app o desde el enlace de la invitación.

2. **Cuenta nueva (enlace de invitación)**:
   - Si el correo no pertenece a una cuenta, se crea una invitación `pending` con token de un solo uso y vencimiento.
   - El invitante comparte el enlace (o, si se integra un proveedor de correo —hoy no existe en el repositorio—, se envía).
   - Al abrir el enlace, el usuario inicia sesión o crea cuenta; tras registrarse, el servidor acepta la invitación solo si el token es válido, no está usado/revocado/vencido y, si la invitación está ligada a un correo, coincide con el correo verificado de la cuenta.
   - La aceptación crea la membresía y marca la invitación como `accepted` en la misma transacción.

### 5.2 Requisitos de cuenta y verificación

- La aceptación de una invitación requiere sesión autenticada (`auth.uid()`).
- Para invitaciones ligadas a correo, se requiere correo verificado en Auth (o verificación equivalente) antes de unir la cuenta; esto evita que alguien con acceso temporal a un correo no verificado consuma una invitación ajena. La configuración exacta de verificación de correo es una decisión de infraestructura ya existente en Supabase Auth; no se cambia en esta propuesta. **Hecho local verificado:** `supabase/config.toml` tiene `enable_confirmations = false`; el estado remoto de Auth no se comprobó en esta tarea y deberá validarse por entorno antes de implementar. La ruta de invitación no existe hoy y `authGuardRedirect` pierde el destino original.
- Un usuario autenticado no puede aceptar una invitación destinada a otra cuenta/correo.
- El flujo de registro debe conservar la invitación de destino (deep link/query segura) sin exponer el token en logs ni en analítica.

### 5.3 Notificaciones

- Al crear una invitación: notificación en la app para el usuario existente (categoría `project`, `target_id` del proyecto, texto sin correo ni token).
- Al aceptar: notificación opcional al invitante.
- `notifications` no permite `INSERT` al cliente; la inserción se hace desde la función de servidor en la misma transacción que corresponda.
- La entrega por correo electrónico queda **pendiente**: el repositorio no contiene proveedor de email; no se asume ninguno.
- El sistema general de Notificaciones (bandeja interna, push, preferencias personales, entregas y reintentos) se especifica en `docs/propuesta-notificaciones-y-recordatorios.md`. Las notificaciones de invitaciones son avisos emitidos por ese sistema general: no crean, aceptan ni revocan invitaciones y nunca incluyen token ni correo de terceros. Las preferencias personales de notificación no son roles ni permisos de este módulo. Estado local verificado: `notifications` existe y el cliente no puede insertar; el generador de avisos del sistema general aún no está implementado (ver `docs/propuesta-notificaciones-y-recordatorios.md` §5).

---

## 6. Modelo de datos propuesto (conceptual, sin DDL)

### 6.1 `project_invitations` (tabla nueva propuesta)

| Columna | Propósito |
| --- | --- |
| `id uuid` | Identificador de la invitación. |
| `project_id uuid` | Proyecto destino, `ON DELETE CASCADE`. |
| `role text` | Rol ofrecido (`admin`, `collaborator`, `viewer`; `owner` solo vía transferencia). |
| `invited_by uuid` | Usuario que invita; referencia a la cuenta. |
| `invitee_user_id uuid` nullable | Cuenta existente invitada, si se conoce. |
| `invitee_email_normalized text` nullable | Correo normalizado para invitaciones a cuentas nuevas o para mostrar al invitante; **nunca seleccionable por terceros**. |
| `token_hash text` nullable | Hash del token del enlace; nunca se almacena el token en claro ni se expone en listados. |
| `status text` | `pending`, `accepted`, `expired`, `revoked` (`CHECK`). |
| `expires_at timestamptz` | Vencimiento; duración definida por producto (no fijada en este documento). |
| `accepted_at`, `accepted_by` | Trazabilidad de aceptación (el aceptante debe coincidir con la identidad invitada). |
| `revoked_at`, `revoked_by` | Trazabilidad de revocación. |
| `created_at`, `updated_at` | Auditoría temporal. |

Restricciones propuestas:

- `CHECK (status IN ('pending','accepted','expired','revoked'))`.
- `CHECK (invitee_user_id IS NOT NULL OR invitee_email_normalized IS NOT NULL)`.
- `CHECK (role <> 'owner')` en invitaciones (la propiedad solo cambia por transferencia).
- `CHECK` de coherencia: `accepted` exige `accepted_at`; `revoked` exige `revoked_at`.
- Índice único parcial para impedir más de una invitación `pending` activa por proyecto e invitado (por `invitee_user_id` o por correo normalizado).
- Índice por `project_id, status` y por `token_hash` (único parcial cuando no es nulo).
- `project_members` no debe ser escribible directamente por `authenticated`: en la Fase 1 se sustituyen las escrituras por RPC atómicas y se revoca `INSERT/UPDATE/DELETE` directo (ver `docs/modelo-colaboracion-y-permisos.md` §8–§9). Hoy `authenticated` conserva DML directo porque `20261129000000_authenticated_table_grants.sql` lo concedió y `20261130000000_least_privilege_hardening.sql` no lo revocó.
- No se añade `ON DELETE CASCADE` desde `auth.users` al invitante sin revisar retención: la trazabilidad puede conservarse con `ON DELETE SET NULL` o mantenerse; decisión pendiente (§15). `invited_by` referencia `auth.users(id)` sin acción `ON DELETE`.

### 6.2 `project_members` (existente)

- Se mantiene tal cual: solo contiene membresías vigentes (`owner`, `admin`, `collaborator`, `viewer`).
- Opcionalmente, añadir `invitation_id` o tabla de auditoría para saber por qué invitación entró cada miembro; no es imprescindible para el flujo mínimo.
- `invited_by` ya existe; conviene revisar su FK (`auth.users`) para que el borrado de cuentas no quede bloqueado o pierda trazabilidad (decisión §9).

### 6.3 Tokens de invitación

- Token aleatorio de alta entropía (propuesta: al menos 128 bits), de un solo uso, transmitido solo en el enlace.
- En base de datos se guarda solo su hash. La búsqueda se hace por hash; el token claro nunca se persiste ni se devuelve en listados.
- Reenviar/regenerar invalida el token anterior y actualiza `expires_at` (o crea una nueva invitación, según decisión §7).
- Los tokens no se registran en logs, notificaciones, actividad visible ni mensajes de error.

### 6.4 Auditoría

- Cada transición relevante (invitación creada/revocada/aceptada/vencida, rol cambiado, miembro retirado, propiedad transferida) debe quedar registrada con actor, objetivo y fecha.
- Puede añadirse una tabla `project_membership_events` o reutilizar `activity_log` con una extensión cuidadosa (hoy `activity_log` solo se escribe por triggers y tiene `project_id` obligatorio). La decisión de dónde auditar y por cuánto tiempo se retiene queda pendiente; no debe exponerse el correo del invitado en el historial visible para todos los miembros.

### 6.5 Planes y límites (conceptual)

No se propone ninguna tabla con precios. Si producto aprueba planes con límites, el modelo mínimo sería:

- `plans` (código, nombre visible, activo) — sin importes.
- `plan_entitlements` (código de plan, clave de capacidad, valor entero/booleano) — p. ej. `max_project_members`, `max_pending_invitations`, `max_owned_projects`, `shared_subscriptions_enabled`.
- `account_plans` (titular: `user_id` o futuro `workspace_id`, plan, vigencia desde/hasta, origen manual/promoción).

Los **valores** de esas capacidades, los nombres comerciales, los precios, la moneda, los periodos de prueba y la pasarela de pago quedan explícitamente pendientes de aprobación y **no se definen en esta propuesta**. Mientras no exista un modelo comercial aprobado, el servidor puede aplicar límites técnicos configurados como constantes/parámetros, sin cobro.

---

## 7. Estados de invitación y transiciones

### 7.1 Estados

| Estado | Significado | ¿Puede aceptarse? | ¿Consume plaza de límite? |
| --- | --- | --- | --- |
| `pending` | Creada, no revocada y dentro de `expires_at`. | Sí, si identidad/token válidos y recursos permitidos. | Sí (propuesta, pendiente de confirmar con reglas de plan). |
| `accepted` | Aceptada y membresía creada atómicamente. | No. | No (ya es miembro; cuenta para límite de miembros). |
| `expired` | Superó `expires_at` sin aceptarse. | No. | No. |
| `revoked` | Anulada por owner/admin o por cierre del proyecto. | No. | No. |

No se define el estado «rechazada» en esta propuesta; si producto desea que el invitado pueda declinar explícitamente, deberá aprobarse un estado adicional y sus reglas.

### 7.2 Transiciones válidas

| Desde | Evento | Hacia | Notas |
| --- | --- | --- | --- |
| — | `create_project_invitation` | `pending` | Verifica rol del invitante, límites, duplicados y ausencia de miembro existente. |
| `pending` | Aceptación válida | `accepted` + alta en `project_members` | Una transacción: bloquear invitación, comprobar `status = 'pending'` y `expires_at > now()`, validar identidad, comprobar límite de miembros, insertar membresía, actualizar invitación, auditar y notificar. |
| `pending` | `revoke_project_invitation` | `revoked` | Por owner/admin; inmediato e idempotente; el enlace deja de funcionar. |
| `pending` | Paso del tiempo (`expires_at <= now()`) | `expired` | Puede calcularse de forma perezosa al leer/aceptar (`pending` + vencida se trata como expirada) y/o marcarse con un job; la aceptación siempre comprueba la hora del servidor. |
| `pending` | Reenvío/regeneración | `pending` (nuevo token y vencimiento) o nueva invitación `pending` | Decisión de implementación; la invitación anterior no debe permitir acepción con el token viejo. |
| `expired` | Reenvío | Nueva `pending` o reactivación controlada | Propuesta recomendada: crear una invitación nueva y conservar la vencida como historial. |
| `revoked` | Nuevo intento de invitación | Nueva `pending` | Permitido si ya no es miembro y respeta límites; la revocada no se reabre. |
| `accepted` | — | Terminal | Para salir del proyecto se usa `remove_project_member`; para volver a entrar se crea una invitación nueva. |
| `pending`/`expired`/`revoked` | Eliminación del proyecto | Cascada por FK | Las invitaciones del proyecto desaparecen con él o se archivan; decisión de retención pendiente. |

### 7.3 Reglas de aceptación y carreras

- La aceptación debe ejecutarse contra la hora del servidor y con bloqueo de la fila de invitación (`FOR UPDATE`) para evitar dobles aceptaciones concurrentes.
- Si el usuario ya es miembro del proyecto (por ejemplo, fue añadido o aceptó otra invitación en paralelo), la invitación no debe duplicar membresía: se rechaza con un error claro y se marca/revoca según la regla que se apruebe.
- Si el proyecto fue archivado/eliminado o el invitante perdió su rol, la invitación debe fallar de forma segura; la aceptación valida que el proyecto siga existiendo y que el rol ofrecido sea válido.
- El límite de miembros se comprueba dentro de la misma transacción y bajo bloqueo del proyecto/plan para que dos aceptaciones simultáneas no superen el límite.
- Los estados se exponen al invitante sin filtrar datos sensibles; el invitado ve su estado al abrir el enlace (válida, vencida, revocada, ya aceptada) sin revelar detalles de otras invitaciones.

---

## 8. Operaciones de servidor y atomicidad

Nombres conceptuales; **no implementados** en esta rama. Todas se ejecutarían como RPC `SECURITY DEFINER` con `search_path` fijado, `EXECUTE` solo para `authenticated` (salvo funciones internas de worker), validación de `auth.uid()` y transacción única.

| Operación | Actor permitido | Validaciones y efectos |
| --- | --- | --- |
| `create_project_invitation` | Owner/admin del proyecto | Normaliza correo; verifica rol; impide invitar a miembro existente; comprueba invitación activa duplicada; resuelve cuenta existente en servidor sin exponer correo; comprueba límites; genera token/hash y vencimiento; inserta invitación y notificación; audita. |
| `resend_project_invitation` | Owner/admin del proyecto | Bloquea invitación; solo `pending`/`expired` (no `accepted`/`revoked`); rota token y vencimiento; aplica límite de reenvíos; audita; devuelve enlace una sola vez. |
| `revoke_project_invitation` | Owner/admin del proyecto | Bloquea; si `pending`, cambia a `revoked`, registra actor/fecha, invalida token; idempotente si ya estaba revocada. |
| `accept_project_invitation` | Usuario autenticado destinatario | Bloquea invitación y proyecto; valida token/identidad/correo; convierte vencida a `expired` si corresponde; comprueba estado, límites y que no sea ya miembro; inserta membresía, marca `accepted`, audita y notifica al invitante. |
| `list_project_invitations` | Owner/admin del proyecto | Devuelve vista segura (nombre visible, rol, estado, vencimiento, fechas) **sin** `token_hash` ni correos de terceros no autorizados. Alternativa: vista/RLS de solo lectura. |
| `change_project_member_role` | Owner/admin | Bloquea membresía y proyecto; impide tocar al owner o asignar `owner`; valida rol; actualiza; audita; invalida caché cliente al recibir respuesta. |
| `remove_project_member` | Owner/admin | Bloquea; impide retirar al owner; ejecuta reglas de dependencias (§9); elimina membresía; revoca invitaciones activas del usuario en el proyecto; audita. |
| `transfer_project_ownership` | Owner actual | Bloquea proyecto y membresías; valida que el destino sea miembro aceptado; actualiza `projects.owner_id`, roles de ambos, revoca/actualiza invitaciones si aplica y audita en una transacción. |
| `leave_project` (opcional) | Miembro no owner | Permite abandonar el proyecto si el producto lo permite; rechaza al owner sin transferencia previa; aplica reglas de dependencias. |
| `delete_account` (flujo futuro) | Propia cuenta | No implementado; requiere resolver propiedad de proyectos, referencias y contenido (§9). Se ejecutaría en servidor, nunca borrando `auth.users` desde el cliente. |

Todas las operaciones de escritura deben ser **idempotentes** o devolver conflicto claro cuando se repitan (por ejemplo, aceptar dos veces, revocar algo ya revocado). Las notificaciones, auditoría y cambios de membresía ocurren en la misma transacción que la operación principal.

---

## 9. Eliminación: invitaciones, membresías, cuentas y proyectos

### 9.1 Revocar una invitación

- Cambia estado a `revoked` y elimina la validez del token.
- No borra la fila (historial) salvo política de retención que se apruebe.
- El enlace muestra un mensaje claro de invitación revocada; no permite reintentar con el mismo token.
- Un nuevo intento de invitar a la misma persona crea una invitación nueva si ya no es miembro.

### 9.2 Retirar una persona de un proyecto

Al borrar la fila de `project_members`:

- **Efecto inmediato en autorización**: la persona pierde acceso a los datos del proyecto en la siguiente consulta, porque RLS evalúa la membresía en base de datos. No depende de que el cliente cierre sesión ni de un token específico del proyecto.
- **Invitaciones pendientes**: deben revocarse en la misma operación para que un enlace anterior no vuelva a incorporar a la persona retirada.
- **Contenido y autoría**: tareas creadas/asignadas, ocurrencias completadas, comentarios, eventos propios, herramientas creadas, tiempo registrado y archivos pueden quedar referenciando a la persona (`created_by`, `assigned_to`, `completed_by`, `author_id`, `owner_id`, etc.). Propuesta: conservar el contenido y mostrar el nombre visible o «Miembro retirado» según lo que se apruebe; no borrar tareas/eventos/comentarios en cascada al retirar una membresía.
- **Finanzas** (reglas actualizadas por la independencia aprobada entre proyectos y suscripciones):
  - Suscripciones y movimientos con `owner_id = persona` y `project_id = proyecto` siguen siendo legibles por los miembros del proyecto solo en la medida en que se autorice la presentación de la participación económica; la autorización de la suscripción en sí es independiente. Mientras el modelo actual siga vigente, **solo la persona propietaria puede editarlos/borrarlos**, lo que deja registros huérfanos de gestión si se retira sin resolverlo. Antes de retirar se debe avisar y resolver la dependencia de forma explícita y auditada (por ejemplo, transferir esos registros a otro miembro autorizado o conservarlos con una política aprobada). Nunca se borran ni reasignan silenciosamente.
  - `cost_distributions.user_id` apunta a la cuenta destinataria y tiene `ON DELETE CASCADE`; no depende de `project_members`. Retirar la membresía del proyecto no borra esas filas, pero el usuario retirado podría seguir apareciendo como destinatario de distribuciones de suscripciones/gastos. Propuesta: bloquear la retirada mientras existan dependencias activas o exigir una decisión explícita y auditada (reasignar la participación, convertirla a proyecto o ajustarla con confirmación), preservando historial y obligaciones pendientes; sin reasignación ni borrado silenciosos.
  - El borrado de un **proyecto** ejecuta hoy `cleanup_project_before_delete()`, que elimina en cascada `cost_distributions` con `project_id` y suscripciones/movimientos con ese `project_id` **sin comprobar `owner_id` ni otros proyectos relacionados**; puede afectar datos de otros propietarios. Debe corregirse en la Fase 7 antes de habilitar borrado/gestión avanzada. Ver `docs/modelo-colaboracion-y-permisos.md` §8 (R7, R8) y `docs/propuesta-suscripciones-compartidas.md` §8.2 y §9.
  - La salida de una suscripción (registrada aparte, en el sistema de suscripciones) no elimina la membresía del proyecto, y la salida del proyecto no elimina la participación en la suscripción.
- **Tareas personales**: las tareas con `project_id IS NULL` y `assigned_to`/`created_by` de la persona no pertenecen al proyecto y no se tocan.
- **Registros propios fuera del proyecto**: eventos personales, tiempo en otros proyectos o finanzas propias no se ven afectados.

### 9.3 Propiedad del proyecto

- El `owner` no puede retirarse/transferirse por `remove_project_member`; debe usar `transfer_project_ownership` o eliminar el proyecto.
- La transferencia actualiza `projects.owner_id`, la membresía del nuevo owner (rol `owner`) y la del anterior (rol que apruebe producto; el trigger existente combina inserción/actualización; debe revisarse para que el owner anterior no quede duplicado ni con rol `owner`).
- Si el owner anterior desea abandonar tras transferir, usa `leave_project`/`remove_project_member` como cualquier miembro.

### 9.4 Eliminar cuenta

- **Hoy no es seguro borrar `auth.users` directamente**: distintas FK usan `ON DELETE CASCADE` (perfil, membresías, suscripciones propias, movimientos propios, tiempo propio, eventos propios, notificaciones) mientras otras columnas de autoría (`tasks.created_by`, `events.created_by`, `subscriptions.created_by`, `transactions.created_by`, `external_tools.created_by`, `activity_log.actor_id`, `project_members.invited_by`, etc.) no tienen acción en cascada y bloquearían o dejarían referencias inconsistentes. Además, borrar en cascada cuentas podría eliminar finanzas compartidas y distribuciones ajenas.
- Propuesta de flujo futuro (no implementado): una operación de servidor que:
  1. verifique que la cuenta no posee proyectos activos (o exija transferirlos/eliminarlos antes);
  2. revise dependencias financieras (suscripciones/movimientos propios, distribuciones como destinatario) y ofrezca transferencia/limpieza aprobada;
  3. decida anonimización vs borrado de contenido aportado (tareas, comentarios, eventos, actividad), conservando integridad referencial;
  4. cancele invitaciones pendientes creadas por la cuenta o dirigidas a ella según retención;
  5. borre objetos de Storage vía cola transaccional (`storage_cleanup_jobs`/worker existente);
  6. elimine la cuenta de Auth usando credenciales de servidor (service role/Edge Function), nunca desde Flutter.
- Retención legal/contable de registros financieros y auditoría: pendiente de aprobación; no se inventa un plazo.

### 9.5 Eliminar proyecto

- Solo el owner; los triggers de limpieza actuales borran finanzas, eventos, facturas, notificaciones y miembros; las invitaciones nuevas deben eliminarse en cascada o archivarse según retención.
- **Riesgo verificado:** `cleanup_project_before_delete()` (en `supabase/migrations/20261123000100_delete_cleanup.sql`) borra `subscriptions` y `transactions` con `project_id = old.id` sin comprobar `owner_id` ni si la suscripción está relacionada con otros proyectos; además `cost_distributions.project_id` tiene `ON DELETE CASCADE`. Borrar un proyecto podría eliminar suscripciones, movimientos o participaciones de otros propietarios/proyectos. Debe corregirse en la Fase 7: resolver vínculos y dependencias antes de borrar, limitar la limpieza a filas propias y auditar; no usar el borrado del proyecto para eliminar silenciosamente participaciones de otros.
- Antes de confirmar, la UI debe advertir de suscripciones compartidas relacionadas, movimientos y consecuencias; las relaciones suscripción-proyecto son de distribución/presentación y no deben tratarse como permisos.

---

## 10. RLS, backend y revocación

### 10.1 Políticas actuales que se conservan

- `projects`, tareas, ocurrencias, herramientas, tiempo, finanzas, facturas, archivos, jardín y actividad mantienen sus políticas por membresía/rol, revisadas y endurecidas en migraciones previas.
- `project_members_select` permite a cualquier miembro ver la lista; se conserva para mostrar nombres y roles.
- `profiles` mantiene los grants columnales (`id`, `display_name`, `avatar_url`) y `get_my_profile()` para el correo propio; no se amplían columnas al cliente.
- `search_profiles` sigue devolviendo solo `id` y `display_name` con límite 20.

### 10.2 Cambios propuestos

1. **Sacar las escrituras de `project_members` del cliente (Fase 1)**:
   - Revocar `INSERT/UPDATE/DELETE` directos de `authenticated` sobre `project_members` cuando existan las RPC de invitación/gestión. Hoy `authenticated` conserva DML directo.
   - Mantener `SELECT` con la política actual.
   - Dejar las políticas RLS de escritura como defensa en profundidad o retirarlas; las RPC `SECURITY DEFINER` validan rol y reglas de negocio y ejecutan la escritura.
   - Eliminar del cliente `ProjectsRepository.addMember`/`updateMemberRole`/`removeMember` como llamadas directas y sustituirlas por las operaciones aprobadas cuando se implemente la UI. No confundir estas RPC con las de `subscription_memberships`, que son tablas, roles y flujos separados.

2. **`project_invitations` sin acceso directo amplio**:
   - Sin `SELECT` directo para `authenticated` sobre el token/hash/correo; los listados se sirven por RPC/vista que devuelve solo columnas seguras (nombre visible, rol, estado, fechas).
   - `INSERT/UPDATE/DELETE` solo mediante RPC de servidor.
   - El invitado no necesita leer la tabla: acepta mediante RPC con el token; si se muestra el estado del enlace, se hace por RPC que valida el hash y devuelve solo estado y nombre del proyecto, sin datos de terceros.
   - Si se opta por RLS directa en lugar de RPC, las políticas deben impedir que un miembro cualquiera lea correos/tokens y permitir solo al owner/admin gestionar filas de su proyecto; aun así las transiciones de estado y límites requieren lógica de servidor.

3. **Aceptación y límites en servidor**:
   - `accept_project_invitation` comprueba identidad, token, estado, vencimiento, límite de miembros y ausencia de membresía previa dentro de una transacción con bloqueo.
   - `create_project_invitation` comprueba límite de invitaciones activas y rol; no confía en la UI.

4. **Validación de destinos y privacidad**:
   - No se expone correo de otros usuarios en respuestas RPC, errores ni notificaciones.
   - La resolución de cuenta existente se hace por correo normalizado en servidor; la respuesta al invitante no debe servir como oráculo de enumeración de cuentas (ver §11).
   - Si se permite invitar por búsqueda de nombre visible, se usa `search_profiles` y aun así se requiere aceptación; nunca alta directa.

5. **Revocación efectiva**:
   - Revocar invitación invalida el token de inmediato; cualquier intento de aceptación posterior falla en servidor.
   - Retirar miembro elimina la fila de `project_members`; RLS deja de conceder acceso en la siguiente petición. No hace falta revocar el JWT global de Supabase Auth; la autorización de datos es por base de datos.
   - El cliente debe invalidar `projectDetailProvider`, `projectsProvider`, `projectMembersProvider` y los providers de datos del proyecto tras cambios; además, ante un error de permiso debe recargar en lugar de reintentar con datos en caché.
   - Si en el futuro se añade Realtime o caché offline, la revocación debe propagarse/forzar revalidación; hoy no hay Realtime en el proyecto.

6. **Funciones y privilegios**:
   - Todas las funciones nuevas: `SECURITY DEFINER`, `SET search_path = public`, sin confiar en parámetros no validados, `REVOKE ALL FROM PUBLIC`, `GRANT EXECUTE` solo a `authenticated` cuando corresponda.
   - Funciones internas de limpieza/trabajo: solo `service_role`/`postgres`, nunca expuestas a `anon`/`authenticated`.
   - No otorgar `service_role` al cliente ni incrustar claves de servicio en Flutter.

7. **Auditoría**:
   - Inserciones de auditoría dentro de la misma transacción que la operación; no visibles para usuarios ajenos al proyecto; sin correos ni tokens en texto claro.

### 10.3 Pruebas RLS y de backend necesarias (futuras)

- Cada rol frente a cada operación de gestión (owner, admin, collaborator, viewer, ajeno).
- Admin intentando promover a owner, modificar al owner o retirar al owner: rechazo.
- Invitación duplicada, invitación a miembro existente, límite de invitaciones alcanzado.
- Aceptación con token inválido, vencido, revocado, de otro proyecto, de otro correo o dos veces.
- Retiro de miembro: pierde acceso a proyectos, tareas, finanzas y tiempo del proyecto en la siguiente consulta.
- Aceptación concurrente y cambio de rol concurrente: sin duplicados ni escaladas.
- Aislamiento entre dos proyectos y dos usuarios; `search_profiles` no filtra correos; `profiles` no permite `SELECT email`.
- **Independencia proyecto-suscripción:** un miembro del proyecto sin membresía de suscripción no puede leer la suscripción completa ni sus movimientos/facturas; un participante de suscripción sin membresía del proyecto accede a la suscripción según su rol pero no al proyecto; la salida de uno no altera la membresía del otro.
- Transferencia de propiedad: nuevo owner con privilegios, anterior sin privilegios de owner, una sola fila `owner` y rol anterior según la decisión que se apruebe.
- Borrado/retirada con dependencias: un proyecto con suscripciones relacionadas de otros propietarios no las elimina ni deja sin gestión; una persona con obligaciones pendientes conserva historial y saldos gestionables por el owner.

---

## 11. Privacidad, seguridad y abuso

- **Correos**: no se exponen a otros miembros ni en listados; `profiles` mantiene grants columnales; la invitación puede mostrar al invitante el correo que él mismo escribió, no correos de terceros.
- **Enumeración de cuentas**: la creación de invitación no debería revelar si un correo existe (usar mensaje genérico de invitación enviada/creada). Si producto necesita distinguir «usuario existente» de «enlace para registro», debe aprobarse el trade-off de privacidad.
- **Tokens**: alta entropía, hash en base de datos, un solo uso, vencimiento definido por producto, invalidación al revocar/reenviar, comparación por hash de búsqueda indexada; no registrar tokens en logs, analítica, notificaciones ni mensajes de error.
- **Abuso**: limitar tasa de creación/reenvío por proyecto y por cuenta (valores a definir), máximo de invitaciones pendientes, bloqueo de invitaciones masivas; límites aplicados en servidor.
- **Escalada de privilegios**: guardrails de owner/admin existentes y nuevos; transferencia explícita; nadie puede autoasignarse un rol superior; las RPC nunca aceptan `actor_id` del cliente (usan `auth.uid()`).
- **Invitado sin consentimiento**: no se crea membresía ni se comparten datos del proyecto antes de `accepted`; el enlace muestra solo información mínima del proyecto y del invitante (nombre visible) antes de aceptar.
- **Datos financieros**: ver §14 y `docs/modelo-colaboracion-y-permisos.md` §5–§6.

---

## 12. Planes y límites (sin precios)

### 12.1 Punto de partida

- En el repositorio **no existe** ninguna tabla, columna ni provider de planes comerciales de DíaUno. El plan gratuito de Supabase es del proveedor de infraestructura y no modela límites de producto.
- Por tanto, cualquier plan/límite que se describa es propuesta arquitectónica sin valores numéricos ni precios.
- **[Aprobado]** Planes, precios, límites y facturación quedan en una fase posterior condicional (Fase 11 del plan integrador); no bloquean ni forman parte de las fases 1–10.

### 12.2 Qué es arquitectura y qué no

Respaldado por la arquitectura actual:

- Los límites deben aplicarse en el servidor (RPC/trigger/constraint), no solo en la UI.
- Deben medirse por proyecto/cuenta con las entidades existentes (`project_members`, `project_invitations`, `projects`, `subscriptions`).
- Un cambio de plan no debe borrar datos ni miembros automáticamente; si una cuenta supera el límite tras bajar de plan, se bloquean nuevas altas/invitaciones y se muestra aviso.
- Las comprobaciones de límite deben ir en la misma transacción que la creación de la invitación/membresía y bajo bloqueo para evitar carreras.
- Los límites deben devolver errores tipados («límite de miembros alcanzado», «límite de invitaciones pendientes alcanzado») que la UI pueda presentar.
- Los valores deben ser configurables en servidor (tabla de plan/entitlements o parámetros) sin recompilar la app.

Pendiente de aprobación de producto/negocio (no decidido aquí):

- Existencia de planes gratuitos/pagos, nombres, precios, monedas, impuestos, pruebas, gracia, prorrateo o pasarela de pago.
- Qué límites existen y sus valores numéricos (miembros por proyecto, invitaciones pendientes, proyectos por cuenta, suscripciones compartidas, etc.).
- Ámbito del plan: por cuenta propietaria, por proyecto o por futuro workspace/organización (hoy no hay tabla de organizaciones).
- Si las invitaciones pendientes y los miembros cuentan para el límite; si el owner ocupa plaza; si los admins tienen cupo propio.
- Comportamiento comercial en downgrade (solo bloquear nuevas altas vs modo lectura vs periodo de gracia) — la arquitectura recomienda no borrar datos.
- Duración de invitaciones y de reintentos de envío.

### 12.3 Capacidades candidatas a límite (sin cifras)

Solo como catálogo de claves futuras, sin comprometer valores:

- `max_project_members`: miembros activos por proyecto.
- `max_pending_invitations`: invitaciones pendientes simultáneas por proyecto.
- `max_owned_projects`: proyectos activos por cuenta/titular.
- `max_shared_subscriptions` o `shared_subscriptions_enabled`: suscripciones compartidas entre proyectos.
- `max_admin_members` (opcional, si producto quiere acotar administradores).
- Retención de historial de invitaciones/auditoría.

---

## 13. Pantallas necesarias (cuando se apruebe implementar)

### 13.1 Pestaña «Personas» del proyecto

- **Cabecera**: título «Personas», contador de miembros y botón principal «Invitar persona» (oculto/deshabilitado según rol y límite).
- **Sección Miembros**: lista con avatar/inicial, nombre visible, chip de rol (`Propietario`, `Administrador`, `Colaborador`, `Lector`) y menú de acciones según permisos:
  - cambiar rol (diálogo con descripción de cada rol),
  - retirar del proyecto (confirmación con advertencia de consecuencias y dependencias),
  - transferir propiedad (solo owner, flujo destacado).
- **Sección Invitaciones pendientes** (visible para owner/admin): nombre/correo mostrado según privacidad, rol, fecha de vencimiento, acciones «Reenviar» y «Revocar». Estados `vencida`/`revocada` se muestran solo si se decide conservar historial visible; por defecto pueden quedar fuera del listado activo.
- **Estados**: carga con skeleton; error con reintento; vacío cuando solo está el owner; límite alcanzado con mensaje y sin prometer planes/precios no aprobados.
- **Responsive**: lista y acciones utilizables a 320/390 px sin desbordes y diálogos adaptados a móvil/escritorio; claro/oscuro con tokens existentes; foco por teclado y semántica de botones.

### 13.2 Diálogo/sheet de invitación

- Campo para correo electrónico (o búsqueda por nombre visible si se aprueba), selector de rol con explicación breve y validación en cliente/servidor.
- Mensaje de confirmación genérico y opción de copiar enlace si el flujo de cuenta nueva lo requiere.
- Manejo de errores: ya es miembro, invitación pendiente existente, límite alcanzado, error de red.
- Variante móvil como bottom sheet/pantalla completa con scroll y botones accesibles con teclado abierto.

### 13.3 Aceptar invitación

- Ruta profunda (por ejemplo `/invitations/:token`, nombre a confirmar) que:
  - si no hay sesión: redirige a inicio de sesión/registro conservando el destino sin exponer el token en logs;
  - si hay sesión: muestra carga, luego estado (válida con proyecto/rol/invitante, vencida, revocada, ya aceptada, correo no coincide) y botón «Aceptar invitación» solo cuando procede;
  - tras aceptar: confirma, invalida providers y navega al proyecto (pestaña Personas o inicio del proyecto).
- Para cuentas nuevas: registro con correo prellenado (bloqueado si la invitación está ligada a ese correo), verificación si el proyecto lo exige y aceptación automática/manual tras verificar.

### 13.4 Notificaciones e invitaciones recibidas

- La campana/notificaciones puede mostrar «Te invitaron a <proyecto>» con enlace a la pantalla de aceptación (sin exponer el token en el texto de la notificación; se obtiene al abrir la invitación autenticada).
- Si se conserva un listado de invitaciones recibidas, mostrar estado y proyecto con datos mínimos.
- La entrega de estos avisos (bandeja interna, push, preferencias y reintentos) corresponde al sistema general descrito en `docs/propuesta-notificaciones-y-recordatorios.md`; las preferencias personales de notificación no alteran roles ni autorización.

### 13.5 Transferencia de propiedad y retirada

- **Transferir propiedad**: seleccionar miembro destino, explicación de efectos, confirmación reforzada; estado de éxito/error.
- **Retirar miembro**: diálogo con dependencias detectadas (registros financieros propios en el proyecto, distribuciones que lo referencian) y acciones disponibles; nunca un borrado silencioso que rompa finanzas.
- **Abandonar proyecto** (si se aprueba): solo para no owner; mismas validaciones.

### 13.6 Sin implementación en esta rama

Estas pantallas no se crean ahora. La pestaña «Personas» permanece con `_MembersTab` informativo y las pruebas actuales garantizan que no consulta `projectMembersProvider` ni ofrece acciones.

---

## 14. Auditoría de riesgos aplicable a personas y proyectos

Hechos verificados en el repositorio local; **ningún riesgo está corregido por esta actualización documental**. El consolidado completo con IDs R1–R14 está en `docs/modelo-colaboracion-y-permisos.md` §8 y los riesgos financieros específicos en `docs/propuesta-suscripciones-compartidas.md` §9.

| ID | Hallazgo verificado | Impacto | Mitigación recomendada | Fase |
| --- | --- | --- | --- | --- |
| R1 | `authenticated` conserva `SELECT/INSERT/UPDATE/DELETE` en `project_members`; RLS permite al owner insertar rol `owner` y al admin gestionar filas distintas de la del owner; `ProjectsRepository.addMember` hace `upsert` directo. | Alto: alta de miembros sin consentimiento o escalada desde PostgREST aunque la UI esté congelada. | RPC atómicas de gestión/invitación; revocar DML directo al estar listas; conservar `SELECT` acotado; pruebas RLS por rol. | 1, 2 |
| R2 | No existen `project_invitations`, RPC de aceptación, ruta `/invitations/:token` ni retorno tras login; `authGuardRedirect` pierde el destino original; `config.toml` local tiene `enable_confirmations=false` (remoto no comprobado). | Alto: sin consentimiento verificable ni enlaces utilizables; riesgo de perder invitación o exponer token. | Modelar invitaciones con token hash, un solo uso y vencimiento; RPC de aceptar con bloqueo; ruta segura con retorno permitido; validar verificación de correo por entorno. | 2, 8, 9 |
| R4 | La RLS local permite a cualquier miembro del proyecto leer `subscriptions`, `transactions` e `invoices` enlazados por `project_id` y derivar lectura de `cost_distributions` desde la membresía del proyecto; `subscriptions.project_id` solo admite un proyecto. | Alto: contradice la independencia aprobada y no modela varios proyectos relacionados. | Autorización de suscripción por `subscription_memberships`; relación 0..N sin permisos; exponer al proyecto solo participación económica autorizada mediante vista/RPC acotada. | 3, 5, 7 |
| R5 | `profiles` mantiene grants columnales sin `email` y `search_profiles` solo devuelve `id`/`display_name` (límite 20); no existe proveedor de correo ni flujo de resolución de invitados; la verificación de correo local está desactivada. | Medio/alto: enumeración de cuentas, invitaciones a correos no verificados o flujo de correo inexistente. | Resolución de correos en servidor, mensajes genéricos, no exponer correos de terceros, verificación según entorno y proveedor de correo solo cuando se apruebe (o enlace manual). | 2, 4, 8 |
| R6 | La transferencia de propiedad de proyecto depende de triggers (`guard_project_owner_change`, `sync_project_owner_change`), pero el owner anterior pasa siempre a `collaborator` y no hay RPC dedicada de transferencia. | Medio: rol del anterior owner fijado sin aprobación; transferencia sin operación atómica ni auditoría completa. | RPC atómica de transferencia con bloqueo, owner único, rol resultante aprobado y auditoría; igual criterio para suscripciones. | 7 |
| R7 | `cost_distributions.user_id` y los `owner_id` financieros no dependen de `project_members`; cascadas de `cost_distributions`/`subscriptions`/`transactions` pueden borrar o dejar inmutables registros al retirar una persona o cuenta. | Alto: pérdida de historial, participaciones huérfanas o saldos pendientes sin gestor. | Salida con fecha efectiva, revocación de acceso futuro, conservación de historial/obligaciones/pagos, gestión de saldos por owner; sin borrado ni reasignación silenciosa. | 5, 6, 7 |
| R8 | `cleanup_project_before_delete()` borra suscripciones, movimientos y distribuciones con `project_id = old.id` sin comprobar `owner_id` ni otros proyectos relacionados. | Alto: borrar un proyecto puede eliminar finanzas de otros propietarios o proyectos. | Rediseñar el borrado: resolver vínculos/dependencias, bloquear o exigir decisión explícita, limitar limpieza a filas propias y auditar. | 7 |
| R9 | `cost_distributions` acepta `INSERT/DELETE` directos; `saveDistribution` hace `DELETE` + `INSERT` en llamadas separadas, sin atomicidad, y no hay unicidad por destinatario ni versión por periodo. | Alto: repartos parciales o duplicados y pérdida del reparto anterior; impacto directo en la presentación de costos del proyecto. | RPC atómica con bloqueo; versiones por periodo; constraints únicas; revocar DML directo cuando existan RPC; pruebas de fallo y concurrencia. | 5 |
| R10 | `deleteSubscription`/`deleteTransaction` llaman a `_removeReceipts` (borrado en Storage desde cliente) antes del `DELETE` de base de datos, pese a existir `storage_cleanup_jobs` y el worker `storage-cleanup`. | Alto: pérdida de comprobantes si falla el borrado en base de datos; estados parciales sin rollback. | No borrar objetos desde el cliente; borrar/encolar en la misma transacción y dejar la limpieza física al worker con reintentos e idempotencia. | 5, 6, 7 |
| R11 | El resumen financiero suma importes sin agrupar por moneda y la UI los etiqueta como USD. | Medio: totales engañosos con monedas mixtas (CRC/USD). | Agrupar por moneda y conservar la moneda original; no convertir sin política aprobada. | 5 |
| R12 | La pestaña «Personas» está congelada y las pruebas exigen que no consulte `projectMembersProvider`; la UI de detalle no condiciona acciones por rol y el borrado solo comprueba `owner_id` en cliente. | Medio: activar UI antes del backend daría falsa seguridad; cambiar la prueba sin aprobación rompe el contrato actual. | Mantener el congelamiento; validar fases 1–8 antes de la 9; actualizar pruebas deliberadamente; gating por rol y estados de error/permiso. | 9, 10 |
| R13 | No hay proveedor de correo en el repositorio (única Edge Function: `storage-cleanup`) ni tabla de planes/límites. | Medio: invitaciones por correo no completables hoy; tentación de inventar precios/límites. | Permitir enlace manual si se aprueba y no prometer envío automático; planes/precios/límites solo en Fase 11 con aprobación expresa. | 8, 11 |

Operaciones atómicas propuestas específicas (sin implementar): `create_project_invitation`, `resend_project_invitation`, `revoke_project_invitation`, `accept_project_invitation`, `change_project_member_role`, `remove_project_member`, `transfer_project_ownership` y `leave_project` (opcional), junto a las RPC financieras de `docs/propuesta-suscripciones-compartidas.md` §6.1.

---

## 15. Decisiones aprobadas, recomendaciones técnicas y pendientes

### 15.1 Decisiones aprobadas por producto (2026-12-19)

- **Independencia:** la membresía de proyecto y la participación en una suscripción son relaciones distintas; la relación suscripción-proyecto solo distribuye/presenta costos y no hereda permisos en ningún sentido.
- **Matriz funcional de proyecto:** ver proyecto (todos los roles); editar proyecto y gestionar miembros (Owner/Admin); crear y editar tareas (Owner/Admin/Collaborator); eliminar proyecto y transferir propiedad (Owner); gestionar finanzas (Owner/Admin); lectura financiera sujeta a privacidad y autorización de cada recurso.
- **Invitaciones de proyecto:** solo Owner/Admin invitan; aceptación explícita; controles en servidor.
- **Suscripciones compartidas:** sistema independiente con roles Owner/Manager/Participant/Reader y su propia matriz (`docs/modelo-colaboracion-y-permisos.md` §3); solo Owner/Manager invitan; aceptación explícita; permitir suscripciones personales/compartidas sin proyecto. Privacidad/visibilidad de datos de otros participantes queda pendiente.
- **Historial financiero:** separación entre pago al proveedor y aportes de participantes; versiones históricas por periodo con fecha efectiva y cambios solo a periodos futuros; conservación de pagos/obligaciones históricas; no mezclar CRC y USD; salida con fecha, revocación futura, conservación de historial/obligaciones/pagos, autorizador registrado y saldos gestionados por owner, sin borrado ni reasignación silenciosa.
- **Escenarios 1–6** de independencia y visualización de la parte económica del proyecto solo con autorización, sin conceder acceso a la suscripción completa.
- **Planes, precios, límites y facturación:** fase posterior condicional; nada de cifras ni nombres comerciales aquí.
- **Interfaz:** la pestaña «Personas» sigue congelada y solo se activa tras validar backend, RLS y pruebas.

### 15.2 Recomendaciones técnicas (no aprobadas como producto ni implementadas)

- Mantener los cuatro roles `owner`, `admin`, `collaborator`, `viewer` y los helpers/triggers de propiedad existentes; las invitaciones requieren consentimiento y estados `pending`, `accepted`, `expired` y `revoked`.
- Sustituir las escrituras directas de `project_members` (`addMember`/`upsert`) por RPC `SECURITY DEFINER` transaccionales con validación de `auth.uid()`, rol, límites y auditoría; revocar `INSERT/UPDATE/DELETE` directo de `authenticated` cuando estén listas.
- Los tokens de invitación se almacenan como hash, son de un solo uso y nunca se exponen en listados/notificaciones/logs.
- No usar columnas de correo de `profiles` para terceros; mantener grants columnales y resolución de cuentas en servidor; mensajes genéricos contra enumeración.
- La revocación de invitación/membresía es efectiva de inmediato en base de datos; el cliente invalida providers y no confía en caché.
- Retirar a una persona no elimina en cascada contenido ni registros financieros; no se borra `auth.users` directamente desde el cliente; la propiedad se transfiere con flujo dedicado.
- Las invitaciones de proyecto y suscripción pueden compartir servicios técnicos de token/identidad/enlaces, pero no tablas de autorización ni roles.
- No activar la UI de Personas hasta que backend, RLS y pruebas estén completos y validados; pruebas actuales que fijan el congelamiento se actualizan solo de forma deliberada.

### 15.3 Pendientes de aprobación de producto/negocio/seguridad

- Si las invitaciones se hacen por correo, por enlace, por búsqueda de nombre visible o combinación; cómo se equilibra privacidad frente a enumeración de cuentas.
- Duración de la invitación, número de reenvíos permitidos, límites de tasa y si el enlace es de un solo uso por defecto.
- Existencia del estado adicional «rechazada» y qué ocurre si el invitado ignora o deja vencer la invitación; invitación a quien ya es miembro; historial visible de revocadas/vencidas.
- Rol resultante del owner anterior tras transferir un proyecto (hoy el trigger local lo pasa siempre a `collaborator`).
- Qué ocurre al retirar a un miembro con gastos, suscripciones o participaciones financieras: transferir, conservar solo lectura, bloquear o resolver de forma explícita; si se permite «abandonar proyecto» y cómo se audita.
- Alcance exacto de «Gestionar finanzas» del proyecto frente a la autorización independiente de cada suscripción y la privacidad de datos de otros participantes.
- Privacidad/visibilidad de aportes y datos de participantes de suscripciones, y si un `Reader` puede tener obligaciones asignadas (ver `docs/modelo-colaboracion-y-permisos.md` §10.3).
- Proveedor de envío de correo e integración de plantillas (ausente en el repositorio); verificación de correo exigida por entorno (`enable_confirmations` local está en `false`; remoto no comprobado).
- Retención de datos de personas retiradas/cuentas eliminadas, política de anonimización vs borrado y tratamiento de registros financieros históricos; método de borrado de cuenta en Auth (Edge Function/service_role).
- Planes, nombres, precios, monedas, límites numéricos, pruebas, gracia, prorrateo y pasarela de pago: **nada de esto se define aquí**; ámbito del plan (cuenta vs futuro workspace/organización).

---

## 16. Fases aplicables del plan integrador

El plan completo de 10 fases más la fase comercial posterior está en `docs/modelo-colaboracion-y-permisos.md` §9. Esta propuesta se implementa principalmente en:

| Fase integradora | Alcance en personas y proyectos |
| --- | --- |
| 1 | Seguridad de membresías de proyecto: RPC atómicas y revocación de DML directo de `project_members`. |
| 2 | `project_invitations` y RPC de invitar, reenviar, revocar, previsualizar y aceptar con consentimiento. |
| 3 | Modelo independiente de permisos de suscripciones y eliminación de la lectura heredada desde el proyecto (dependencia de independencia). |
| 4 | Invitaciones/aceptación de participantes de suscripción, reutilizando servicios técnicos comunes sin compartir autorización. |
| 6 | Salida segura de miembros y participantes con dependencias, fechas efectivas y conservación de historial. |
| 7 | Transferencia de propiedad de proyecto/suscripción y corrección de `cleanup_project_before_delete()` y cascadas. |
| 8 | Auth, enlaces profundos y notificaciones: retorno a la invitación tras login/registro y verificación por entorno. |
| 9 | Interfaz de Personas e invitaciones (solo tras validar backend/RLS/pruebas; descongela `_MembersTab` y actualiza pruebas de forma deliberada). |
| 10 | Pruebas completas de seguridad, independencia, integridad financiera y UX. |
| 5 | Distribuciones por periodo y aportes: dependencia para la presentación autorizada de costos en el proyecto. |
| 11 (posterior) | Planes, precios, límites y facturación solo con aprobación expresa. |

La numeración de fases puede ajustarse si la técnica lo justifica, pero la UI no se activa antes de que su backend esté validado.

---

## 17. Criterios de aceptación futuros (no ejecutados en esta rama)

1. Existe una tabla/mecanismo de invitaciones con estados y transiciones probadas; no se puede aceptar una invitación vencida/revocada/de otro destinatario.
2. `project_members` deja de aceptar altas directas sin invitación aceptada; DML directo revocado y RLS/RPC cubren owner, admin, collaborator, viewer y ajeno.
3. Invitar a alguien no concede acceso hasta la aceptación; la aceptación crea membresía y marca `accepted` en una sola transacción y es segura ante concurrencia.
4. Revocar invitación o retirar miembro surte efecto en la siguiente consulta; la UI refresca providers y maneja errores de permiso.
5. La independencia se cumple en servidor y pruebas: la membresía de proyecto no concede acceso a suscripciones; la salida de proyecto no elimina participación en suscripción ni viceversa.
6. La retirada de un miembro con dependencias financieras muestra advertencia y no elimina ni reasigna en silencio; no quedan suscripciones/movimientos ineditables sin decisión.
7. La transferencia de propiedad deja un único owner con actualización atómica de roles y auditoría; el borrado de proyecto no elimina finanzas de otros propietarios.
8. Los límites de plan (solo si se aprueban en la fase posterior) se aplican en servidor con errores tipados y sin borrar datos al cambiar de plan; no se incluyen precios en código sin aprobación.
9. Pantallas de Personas, invitación, aceptación, transferencia y retirada funcionan en móvil/escritorio, claro/oscuro y teclado, con pruebas de widgets y RLS.
10. La pestaña «Personas» solo se descongela cuando todo lo anterior esté aprobado e implementado; mientras tanto sigue el estado informativo actual.
11. Se mantienen documentados y cubiertos los riesgos de `saveDistribution`, `_removeReceipts`, `cleanup_project_before_delete()` y resumen multimoneda.

---

## 18. Referencias

- `docs/modelo-colaboracion-y-permisos.md` (referencia conjunta: independencia, matrices aprobadas, escenarios, historial, diseño conceptual, riesgos R1–R14 y plan de fases).
- `docs/propuesta-suscripciones-compartidas.md` (sistema independiente de suscripciones compartidas, repartos por periodo y aportes).
- `docs/propuesta-notificaciones-y-recordatorios.md` (sistema general de Notificaciones, recordatorios y preferencias personales; las preferencias no son roles ni permisos).
- `lib/features/projects/presentation/projects_screens.dart` (`ProjectDetailScreen`, `_MembersTab` informativo).
- `lib/features/projects/data/projects_repository.dart` (`listMembers`, `addMember`, `updateMemberRole`, `removeMember`).
- `lib/features/projects/application/projects_controller.dart` (`projectMembersProvider`, acciones de miembros).
- `lib/features/projects/domain/project.dart` (`ProjectRole`, `canEdit`, `canWriteTasks`).
- `supabase/migrations/20261118000000_initial_schema.sql` (tablas, helpers, políticas RLS base, notificaciones, actividad).
- `supabase/migrations/20261118000500_roles_and_profiles.sql` (guardrails de owner/admin, `get_my_profile`, grants de `profiles`).
- `supabase/migrations/20261118000100_progress_and_search.sql` (`search_profiles`).
- `supabase/migrations/20261123000100_delete_cleanup.sql` (`cleanup_project_before_delete`, limpieza de suscripciones/movimientos y Storage) y `20261130000100_storage_cleanup_jobs.sql` / `20261130000200_storage_cleanup_schedule.sql` / `supabase/functions/storage-cleanup/index.ts` (cola y worker).
- `supabase/migrations/20261129000000_authenticated_table_grants.sql` y `20261130000000_least_privilege_hardening.sql` (privilegios y mínimo privilegio).
- `supabase/config.toml` (configuración local; `enable_confirmations = false`), `lib/core/router/app_router.dart` (`authGuardRedirect` y ausencia de ruta de invitación), `test/widget/mvp_fixes_project_test.dart` (congelamiento de Personas).
- `lib/features/finance/data/finance_repository.dart`, `lib/features/finance/domain/finance.dart`, `lib/features/finance/presentation/finance_screens.dart` (riesgos financieros y operaciones atómicas).
- `docs/preproduccion.md` (formato de referencia y contexto histórico de preproducción; estado remoto no verificado en esta tarea).
