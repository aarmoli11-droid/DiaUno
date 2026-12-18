# DíaUno — Propuesta: gestión de personas y permisos por proyecto

Fecha: 2026-12-18
Rama: `fix/preproduction-tools-and-auth`
Estado: **Propuesta funcional y técnica, no implementada.** No crea migraciones, RPC, tablas, políticas ni pantallas. La pestaña «Personas» de `ProjectDetailScreen` permanece congelada con su estado informativo y sin consultar repositorios ni proveedores de miembros. Tampoco se definen precios, planes comerciales ni límites numéricos concretos.

---

## 1. Resumen ejecutivo

DíaUno ya dispone de una base sólida de autorización por proyecto en PostgreSQL: tabla `public.project_members` con cuatro roles (`owner`, `admin`, `collaborator`, `viewer`), helpers `has_project_role`, `can_read_project` y `shares_project_with`, y políticas RLS por tabla. Sin embargo:

- No existe un modelo de **invitaciones** con ciclo de vida (pendiente, aceptada, vencida, revocada).
- El cliente puede escribir directamente en `project_members` (`upsert` en `ProjectsRepository.addMember`), añadiendo a cualquier UUID de usuario sin consentimiento ni invitación.
- No hay **planes ni límites** de aplicación en el esquema (el plan de Supabase es del proveedor de infraestructura, no un plan de DíaUno).
- La pestaña «Personas» está temporalmente en modo informativo y no debe reactivarse hasta resolver estos puntos.

La propuesta define:

1. Un flujo de **invitación con consentimiento** para cuentas existentes y nuevas, con estados `pending`, `accepted`, `expired` y `revoked`.
2. Operaciones de servidor **atómicas** (RPC conceptuales) que sustituyen las escrituras directas del cliente.
3. Una **matriz de permisos** explícita alineada con la RLS actual, con las brechas que deben cerrarse.
4. Reglas de **eliminación** de invitaciones, membresías, cuentas y proyectos, protegiendo finanzas e historial.
5. Un modelo de **planes y límites sin precios ni cifras inventadas**, con decisiones separadas entre lo respaldado por la arquitectura y lo pendiente de aprobación de producto.
6. Las **pantallas necesarias** para operar todo lo anterior en móvil y escritorio, claro y oscuro.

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
| `public.subscriptions`, `transactions`, `cost_distributions` | Ver `docs/propuesta-suscripciones-compartidas.md`; el propietario del gasto es `owner_id` y los miembros del proyecto pueden leer los registros enlazados por `project_id`. |
| Tablas de planes/invitaciones | **No existen.** No hay tablas de planes, suscripciones SaaS, límites, invitaciones ni tokens. |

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
5. El borrado de una membresía no prevé dependencias financieras (gastos o distribuciones a nombre de la persona) ni la propiedad de proyectos.
6. Las políticas de `project_members` permiten escritura directa desde PostgREST aunque la UI esté congelada.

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

Regla base: **ser invitado no otorga acceso**. El acceso efectivo nace solo cuando la invitación pasa a `accepted` y se crea la membresía en la misma transacción.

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

### 4.2 Roles propuestos para la gestión de personas

Se conservan los cuatro roles existentes. Propuesta de responsabilidades de gestión:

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
- La transferencia de propiedad es una operación aparte; al completarse, ambos miembros se actualizan atómicamente y el proyecto conserva un único owner.
- Un usuario siempre conserva al menos el acceso derivado de ser owner del proyecto (no se puede quedar sin membresía `owner`).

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
- Para invitaciones ligadas a correo, se requiere correo verificado en Auth (o verificación equivalente) antes de unir la cuenta; esto evita que alguien con acceso temporal a un correo no verificado consuma una invitación ajena. La configuración exacta de verificación de correo es una decisión de infraestructura ya existente en Supabase Auth; no se cambia en esta propuesta.
- Un usuario autenticado no puede aceptar una invitación destinada a otra cuenta/correo.
- El flujo de registro debe conservar la invitación de destino (deep link/query segura) sin exponer el token en logs ni en analítica.

### 5.3 Notificaciones

- Al crear una invitación: notificación en la app para el usuario existente (categoría `project`, `target_id` del proyecto, texto sin correo ni token).
- Al aceptar: notificación opcional al invitante.
- `notifications` no permite `INSERT` al cliente; la inserción se hace desde la función de servidor en la misma transacción que corresponda.
- La entrega por correo electrónico queda **pendiente**: el repositorio no contiene proveedor de email; no se asume ninguno.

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
- No se añade `ON DELETE CASCADE` desde `auth.users` al invitante sin revisar retención: la trazabilidad puede conservarse con `ON DELETE SET NULL` o mantenerse; decisión pendiente (§9, §15).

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
- **Finanzas**:
  - Suscripciones y movimientos con `owner_id = persona` y `project_id = proyecto` siguen siendo legibles por los miembros del proyecto (RLS de lectura por `can_read_project`) pero **solo la persona propietaria puede editarlos/borrarlos**. Esto deja registros huérfanos de gestión; antes de retirar se debe avisar y ofrecer transferir esos registros a otro miembro autorizado (operación explícita) o conservarlos solo lectura si producto lo acepta.
  - `cost_distributions.user_id` apunta a la cuenta destinataria. Retirar la membresía del proyecto no borra esas filas (no están ligadas a `project_members`), pero el usuario retirado podría seguir apareciendo como destinatario de distribuciones de suscripciones/gastos de otros. Propuesta: bloquear la retirada si existen distribuciones activas que lo referencian o exigir una decisión explícita: reasignar la participación, convertirla a proyecto o eliminarla con confirmación.
  - El borrado de un **proyecto** sí elimina en cascada distribuciones con `project_id` y, por trigger, suscripciones con ese `project_id`; ver riesgos en `docs/propuesta-suscripciones-compartidas.md` (§7.3, §12).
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
- Antes de confirmar, la UI debe advertir de suscripciones compartidas, movimientos y consecuencias ya documentadas; no debe aprovecharse el borrado del proyecto para eliminar silenciosamente participaciones de otros.

---

## 10. RLS, backend y revocación

### 10.1 Políticas actuales que se conservan

- `projects`, tareas, ocurrencias, herramientas, tiempo, finanzas, facturas, archivos, jardín y actividad mantienen sus políticas por membresía/rol, revisadas y endurecidas en migraciones previas.
- `project_members_select` permite a cualquier miembro ver la lista; se conserva para mostrar nombres y roles.
- `profiles` mantiene los grants columnales (`id`, `display_name`, `avatar_url`) y `get_my_profile()` para el correo propio; no se amplían columnas al cliente.
- `search_profiles` sigue devolviendo solo `id` y `display_name` con límite 20.

### 10.2 Cambios propuestos

1. **Sacar las escrituras de `project_members` del cliente**:
   - Revocar `INSERT/UPDATE/DELETE` directos de `authenticated` sobre `project_members` cuando existan las RPC de invitación/gestión.
   - Mantener `SELECT` con la política actual.
   - Dejar las políticas RLS de escritura como defensa en profundidad o retirarlas; las RPC `SECURITY DEFINER` validan rol y reglas de negocio y ejecutan la escritura.
   - Eliminar del cliente `ProjectsRepository.addMember`/`updateMemberRole`/`removeMember` como llamadas directas y sustituirlas por las operaciones aprobadas cuando se implemente la UI.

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
- Transferencia de propiedad: nuevo owner con privilegios, anterior sin privilegios de owner, una sola fila `owner`.

---

## 11. Privacidad, seguridad y abuso

- **Correos**: no se exponen a otros miembros ni en listados; `profiles` mantiene grants columnales; la invitación puede mostrar al invitante el correo que él mismo escribió, no correos de terceros.
- **Enumeración de cuentas**: la creación de invitación no debería revelar si un correo existe (usar mensaje genérico de invitación enviada/creada). Si producto necesita distinguir «usuario existente» de «enlace para registro», debe aprobarse el trade-off de privacidad.
- **Tokens**: alta entropía, hash en base de datos, un solo uso, vencimiento definido por producto, invalidación al revocar/reenviar, comparación por hash de búsqueda indexada; no registrar tokens en logs, analítica, notificaciones ni mensajes de error.
- **Abuso**: limitar tasa de creación/reenvío por proyecto y por cuenta (valores a definir), máximo de invitaciones pendientes, bloqueo de invitaciones masivas; límites aplicados en servidor.
- **Escalada de privilegios**: guardrails de owner/admin existentes y nuevos; transferencia explícita; nadie puede autoasignarse un rol superior; las RPC nunca aceptan `actor_id` del cliente (usan `auth.uid()`).
- **Invitado sin consentimiento**: no se crea membresía ni se comparten datos del proyecto antes de `accepted`; el enlace muestra solo información mínima del proyecto y del invitante (nombre visible) antes de aceptar.
- **Datos financieros**: ver §13 y el documento de suscripciones compartidas.

---

## 12. Planes y límites (sin precios)

### 12.1 Punto de partida

- En el repositorio **no existe** ninguna tabla, columna ni provider de planes comerciales de DíaUno. El plan gratuito de Supabase es del proveedor de infraestructura y no modela límites de producto.
- Por tanto, cualquier plan/límite que se describa es propuesta arquitectónica sin valores numéricos ni precios.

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

### 13.5 Transferencia de propiedad y retirada

- **Transferir propiedad**: seleccionar miembro destino, explicación de efectos, confirmación reforzada; estado de éxito/error.
- **Retirar miembro**: diálogo con dependencias detectadas (registros financieros propios en el proyecto, distribuciones que lo referencian) y acciones disponibles; nunca un borrado silencioso que rompa finanzas.
- **Abandonar proyecto** (si se aprueba): solo para no owner; mismas validaciones.

### 13.6 Sin implementación en esta rama

Estas pantallas no se crean ahora. La pestaña «Personas» permanece con `_MembersTab` informativo y las pruebas actuales garantizan que no consulta `projectMembersProvider` ni ofrece acciones.

---

## 14. Riesgos financieros y relación con Finanzas

Los riesgos financieros del modelo actual se detallan en `docs/propuesta-suscripciones-compartidas.md` (§12). Resumen aplicable a personas/permisos:

1. **`saveDistribution` con `DELETE` + `INSERT` no atómico**: cualquier gestión de personas que muestre o modifique participaciones debe pasar por operaciones atómicas; no exponer escrituras directas de `cost_distributions` desde la UI de Personas sin resolverlo.
2. **`_removeReceipts` antes del borrado en base de datos**: retirar personas/miembros o cuentas no debe borrar comprobantes desde el cliente antes de la transacción; usar la cola `storage_cleanup_jobs`/worker existente.
3. **Resumen USD con monedas mixtas**: las finanzas compartidas deben agrupar por moneda; la gestión de personas no cambia la moneda de los registros existentes.
4. **Participaciones y propiedad al retirar miembros**: `cost_distributions.user_id` y `owner_id` de finanzas no dependen de `project_members`; la retirada debe revisar estas dependencias para no dejar gastos ineditables o participaciones de una persona sin acceso.
5. **Borrado de proyecto**: `cleanup_project_before_delete()` puede borrar suscripciones de otros propietarios enlazadas por `project_id`; debe acotarse antes de habilitar gestión avanzada de participantes.

Operaciones atómicas propuestas (sin implementar): `replace_subscription_distribution`, `update_subscription_amount`, `delete_subscription_atomic` y eliminación segura de comprobantes vía cola; junto a las RPC de personas de §8.

---

## 15. Decisiones respaldadas por la arquitectura vs pendientes de aprobación

### Respaldadas por la arquitectura y el estado actual del código

- Mantener los cuatro roles `owner`, `admin`, `collaborator`, `viewer` y los helpers/triggers de propiedad existentes.
- Las invitaciones requieren consentimiento: no crear membresía hasta `accepted`, con estados `pending`, `accepted`, `expired` y `revoked`.
- Sustituir las escrituras directas de `project_members` (`addMember`/`upsert`) por RPC `SECURITY DEFINER` transaccionales con validación de `auth.uid()`, rol, límites y auditoría.
- Los tokens de invitación se almacenan como hash y nunca se exponen en listados/notificaciones/logs.
- No usar columnas de correo de `profiles` para terceros; mantener grants columnales y resolución de cuentas en servidor.
- La revocación de invitación/membresía es efectiva de inmediato en base de datos; el cliente invalida providers y no confía en caché.
- Los límites se aplican en servidor, bajo transacción, y un downgrade no borra datos.
- Retirar a una persona no debe eliminar en cascada contenido ni registros financieros sin revisión explícita; la propiedad del proyecto se transfiere con flujo dedicado.
- No borrar `auth.users` directamente desde el cliente ni con `ON DELETE CASCADE` indiscriminado.
- La gestión de personas no se reactiva en la UI hasta que existan backend, RLS y pruebas aprobadas.

### Pendientes de aprobación de producto/negocio/seguridad

- Si las invitaciones se hacen por correo, por enlace, por búsqueda de nombre o combinación; y cómo se equilibra privacidad vs enumeración de cuentas.
- Duración de la invitación, número de reenvíos permitidos, límites de tasa y si el enlace es de un solo uso por defecto.
- Existencia del estado adicional «rechazada» y qué ocurre si el invitado ignora la invitación.
- Comportamiento al invitar a alguien que ya es miembro o cuando el invitante pierde su rol.
- Si cualquier miembro puede ver todas las invitaciones o solo owner/admin; retención/visibilidad del historial de revocadas/vencidas.
- Qué ocurre al retirar a un miembro con gastos, suscripciones o participaciones financieras: transferir, conservar solo lectura, reasignar o bloquear.
- Si se permite «abandonar proyecto» y cómo se audita.
- Planes, nombres, precios, monedas, límites numéricos, pruebas, gracia, prorrateo y pasarela de pago: **nada de esto se define aquí**.
- Ámbito del plan (cuenta vs workspace/organización) y necesidad futura de una tabla de organizaciones/workspaces.
- Proveedor de envío de correo e integración de plantillas (ausente en el repositorio).
- Retención de datos de personas retiradas/cuentas eliminadas y política de anonimización vs borrado.
- Método de borrado de cuenta en Auth (Edge Function/service_role) y tratamiento de registros financieros históricos.

---

## 16. Criterios de aceptación futuros (no ejecutados en esta rama)

1. Existe una tabla/mecanismo de invitaciones con estados y transiciones probadas; no se puede aceptar una invitación vencida/revocada/de otro destinatario.
2. `project_members` deja de aceptar altas directas sin invitación aceptada; RLS/RPC cubren owner, admin, collaborator, viewer y ajeno.
3. Invitar a alguien no concede acceso hasta la aceptación; la aceptación crea membresía y marca `accepted` en una sola transacción y es segura ante concurrencia.
4. Revocar invitación o retirar miembro surte efecto en la siguiente consulta; la UI refresca providers y maneja errores de permiso.
5. La retirada de un miembro con dependencias financieras muestra advertencia y no elimina datos en silencio; no quedan suscripciones/movimientos ineditables sin decisión.
6. Los límites de plan (si se aprueban) se aplican en servidor con errores tipados y sin borrar datos al cambiar de plan; no se incluyen precios en código sin aprobación.
7. Pantallas de Personas, invitación, aceptación, transferencia y retirada funcionan en móvil/escritorio, claro/oscuro y teclado, con pruebas de widgets y RLS.
8. La pestaña «Personas» solo se descongela cuando todo lo anterior esté aprobado e implementado; mientras tanto sigue el estado informativo actual.
9. Se mantienen documentados y cubiertos los riesgos financieros de `saveDistribution`, `_removeReceipts` y resumen multimoneda.

---

## 17. Referencias

- `lib/features/projects/presentation/projects_screens.dart` (`ProjectDetailScreen`, `_MembersTab` informativo).
- `lib/features/projects/data/projects_repository.dart` (`listMembers`, `addMember`, `updateMemberRole`, `removeMember`).
- `lib/features/projects/application/projects_controller.dart` (`projectMembersProvider`, acciones de miembros).
- `lib/features/projects/domain/project.dart` (`ProjectRole`, `canEdit`, `canWriteTasks`).
- `supabase/migrations/20261118000000_initial_schema.sql` (tablas, helpers, políticas RLS base, notificaciones, actividad).
- `supabase/migrations/20261118000500_roles_and_profiles.sql` (guardrails de owner/admin, `get_my_profile`, grants de `profiles`).
- `supabase/migrations/20261118000100_progress_and_search.sql` (`search_profiles`).
- `supabase/migrations/20261123000100_delete_cleanup.sql` y `20261130000100_storage_cleanup_jobs.sql` (borrado y cola de Storage).
- `supabase/migrations/20261129000000_authenticated_table_grants.sql` y `20261130000000_least_privilege_hardening.sql` (privilegios y mínimo privilegio).
- `lib/features/finance/data/finance_repository.dart` y `docs/propuesta-suscripciones-compartidas.md` (riesgos financieros y operaciones atómicas).
- `docs/preproduccion.md` (formato de referencia y contexto de preproducción).
