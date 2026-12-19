# DíaUno — Modelo de colaboración y permisos entre proyectos y suscripciones

Fecha: 2026-12-19
Rama: `fix/preproduction-tools-and-auth`
Estado: **Referencia conjunta de arquitectura y permisos actualizada con decisiones aprobadas (incluye prioridades de producto sobre Tiempo y Notificaciones). No implementada.** Este documento no contiene SQL, DDL, migraciones, código ni cambios de configuración.

Documentos relacionados:

- `docs/propuesta-gestion-personas-proyectos.md`: detalle funcional y técnico de personas, invitaciones y membresías de proyecto.
- `docs/propuesta-suscripciones-compartidas.md`: detalle de suscripciones compartidas, repartos, aportes e historial financiero.
- `docs/propuesta-notificaciones-y-recordatorios.md`: referencia funcional y técnica del sistema transversal de Notificaciones, recordatorios personales, entregas, preferencias y riesgos NR1–NR14.
- `docs/preproduccion.md`: contexto documentado de preproducción (no verificado en esta tarea).

Leyenda usada en la documentación:

- **[Aprobado]**: decisión de producto o regla de diseño aprobada explícitamente.
- **[Recomendación técnica]**: propuesta de arquitectura o seguridad pendiente de implementación.
- **[Pendiente]**: detalle que requiere definición de producto, negocio o seguridad.
- **[No implementado]**: hecho comprobado en el repositorio actual; no existe todavía en el código ni en las migraciones locales.

Hechos verificados en esta auditoría: código y migraciones del repositorio local. El estado de una base remota (preproducción o producción) no se comprobó y no debe inferirse de las migraciones locales.

---

## 1. Regla fundamental: dos relaciones independientes

**[Aprobado]** La pertenencia a un proyecto y la pertenencia a una suscripción son **dos relaciones independientes**.

Una persona puede:

- Pertenecer a un proyecto y no tener acceso a sus suscripciones.
- Participar en una suscripción sin pertenecer al proyecto relacionado.
- Pertenecer a varios proyectos y participar en diferentes suscripciones.
- Tener una suscripción propia que comparta con personas externas a sus proyectos.

La relación entre una suscripción y un proyecto sirve para **distribuir y presentar costos**. No concede permisos automáticamente y no se heredan permisos desde el proyecto hacia suscripciones relacionadas.

Consecuencias técnicas:

- Las tablas, roles, invitaciones y RLS de proyectos y suscripciones se diseñan por separado.
- Las invitaciones pueden reutilizar servicios técnicos comunes (generación y hash de tokens, validación de identidad, entrega de enlaces), pero **no** comparten automáticamente tablas de autorización ni mezclan roles de proyecto con roles de suscripción.
- Las operaciones sensibles se validan en el servidor dentro de transacciones atómicas. La interfaz no sustituye RLS ni las validaciones de las RPC.

Las invitaciones de proyecto y de suscripción son flujos de dominio distintos del sistema general de **Notificaciones**: la invitación y su aceptación viven en sus propias tablas y RPC atómicas; el sistema general solo entrega el aviso correspondiente (bandeja interna y, si procede, push) y nunca crea, acepta ni revoca una invitación. Las preferencias personales de notificación tampoco son roles ni permisos: no conceden acceso ni amplían el conjunto de destinatarios autorizados. El detalle está en `docs/propuesta-notificaciones-y-recordatorios.md` §3.5 y §8.

---

## 2. Colaboración en proyectos

### 2.1 Matriz funcional aprobada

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
- La lectura de información financiera respeta las políticas de privacidad y las autorizaciones de cada recurso.
- La autorización efectiva se aplica en el servidor; ocultar un botón en la UI no es control de seguridad.

El detalle de operaciones, ciclo de vida de invitaciones y modelo conceptual está en `docs/propuesta-gestion-personas-proyectos.md`.

### 2.2 Notas técnicas y brechas actuales

- **[No implementado]** Hoy `project_members` acepta `INSERT/UPDATE/DELETE` directos de `authenticated`; la RLS permite al owner insertar el rol `owner` y a un admin gestionar filas distintas de la del owner. No existe invitación ni consentimiento.
- **[No implementado]** La UI de detalle muestra «Editar» y el botón de nueva tarea sin condicionar por rol; el borrado comprueba solo `owner_id` en el cliente y el rol se muestra como texto crudo. El servidor sí aplica parte de la matriz mediante RLS, pero la UI y las operaciones de gestión están incompletas.
- **[Pendiente / brecha de diseño]** La matriz aprobada dice que Owner y Admin «Gestionan finanzas» del proyecto, mientras la RLS financiera actual limita escribir suscripciones y movimientos a su `owner_id` y los repartos al propietario del origen. Debe definirse cómo se ejerce esa capacidad sin conceder acceso automático a suscripciones ajenas; la gestión de Finanzas del proyecto debe respetar las autorizaciones independientes de cada suscripción.

---

## 3. Suscripciones compartidas: acceso independiente

El sistema de suscripciones compartidas tiene su propio modelo de acceso, independiente de `project_members`.

### 3.1 Matriz funcional aprobada

| Permiso | Owner | Manager | Participant | Reader |
| --- | --- | --- | --- | --- |
| Consultar suscripción | Sí | Sí | Sí | Sí |
| Modificar información | Sí | Sí | No | No |
| Invitar participantes | Sí | Sí | No | No |
| Modificar repartos | Sí | Sí | No | No |
| Confirmar aportes propios | Sí | Sí | Sí | No |
| Consultar historial | Sí | Sí | Sí | Sí |
| Cancelar suscripción | Sí | No | No | No |
| Transferir propiedad | Sí | No | No | No |

### 3.2 Reglas aprobadas

- Una suscripción tiene un **propietario responsable**.
- El propietario conserva el control principal.
- El gestor (`Manager`) administra la suscripción dentro de sus permisos.
- El participante (`Participant`) consulta su parte, sus vencimientos y sus aportes.
- El lector (`Reader`) tiene acceso de consulta sin facultades de modificación ni confirmación de aportes.
- Solo **Owner** y **Manager** pueden invitar participantes.
- La participación exige **aceptación explícita**.
- Ser miembro de un proyecto no concede acceso a otras suscripciones.
- El sistema admite suscripciones personales y compartidas, incluso sin vínculo con ningún proyecto.

### 3.3 Límites de la decisión y pendientes

La matriz es el modelo funcional aprobado. Quedan **[Pendientes]** los detalles de privacidad y visibilidad de los datos de otros participantes: qué nombres, importes, porcentajes, estados de aportes, comprobantes o referencias ve cada rol, y si el participante puede ver el total de la suscripción o solo su parte. También queda pendiente si un `Reader` puede ser asignado como deudor de un aporte, ya que no tiene facultad para confirmar aportes propios.

El detalle funcional, de repartos y de historial está en `docs/propuesta-suscripciones-compartidas.md`.

---

## 4. Separación entre proyectos y suscripciones: escenarios aprobados

1. **Escenario 1 — Miembro de proyecto sin participación en suscripción.** Una persona pertenece a un proyecto, pero no participa en una suscripción vinculada al mismo. No obtiene acceso a los detalles de esa suscripción.
2. **Escenario 2 — Participante sin pertenencia al proyecto.** Una persona participa en una suscripción, pero no pertenece al proyecto relacionado. Puede acceder a la suscripción según su rol de suscripción.
3. **Escenario 3 — Doble relación independiente.** Una persona pertenece a un proyecto y participa en una suscripción. Conserva dos relaciones de permisos independientes; una no deriva de la otra.
4. **Escenario 4 — Suscripción relacionada con varios proyectos.** El costo se distribuye entre los proyectos relacionados sin duplicar el importe original en los totales consolidados.
5. **Escenario 5 — Salida del proyecto con participación vigente.** Una persona abandona un proyecto, pero sigue siendo participante de una suscripción. Su salida del proyecto no elimina automáticamente su participación en la suscripción.
6. **Escenario 6 — Salida de la suscripción con membresía de proyecto vigente.** Una persona abandona una suscripción, pero continúa dentro del proyecto. Conserva su membresía del proyecto, pero pierde acceso a la suscripción según la fecha efectiva de salida.

La interfaz puede mostrar la participación económica de un recurso compartido dentro de un proyecto siempre que la persona tenga autorización para ver ese dato. Mostrar una participación económica **no** equivale a conceder acceso a toda la suscripción.

---

## 5. Historial financiero: pagos al proveedor y aportes de participantes

**[Aprobado]** El sistema distingue dos operaciones que no deben confundirse ni almacenarse como si fueran el mismo hecho.

### 5.1 A. Pago al proveedor

Representa el importe que se paga realmente al proveedor de la suscripción. Debe registrar, como mínimo:

- Suscripción.
- Periodo.
- Importe.
- Moneda.
- Fecha de pago.
- Estado.
- Persona responsable del pago.
- Referencia o comprobante, cuando exista.

### 5.2 B. Aportes de participantes

Representa las obligaciones y aportes de las personas que comparten el costo. Debe registrar, como mínimo:

- Participante.
- Periodo correspondiente.
- Importe asignado.
- Moneda.
- Porcentaje o regla de reparto.
- Estado del aporte.
- Fecha de registro.
- Fecha de confirmación.
- Historial de cambios.

Una contribución de un participante **no** es el pago realizado al proveedor. La aplicación registra y controla estos movimientos; no debe asumir que ejecuta transferencias bancarias ni pagos automáticos.

### 5.3 Versiones históricas de los repartos

**[Aprobado]** Cada periodo de facturación conserva una copia de la distribución vigente.

Ejemplo:

- Enero: participante A aporta 25 %.
- Febrero: participante A aporta 40 %.
- Marzo: participante A aporta 40 %.

El cambio de febrero no modifica enero. Las modificaciones de porcentajes se aplican a periodos futuros según la fecha efectiva aprobada. Los pagos confirmados, aportes y obligaciones históricas se conservan. Los importes mantienen su moneda original; no se suman CRC y USD como si fueran una sola moneda.

El historial financiero debe ser inmutable o contener correcciones trazables (por ejemplo, nuevos movimientos/ajustes que referencien el original), sin sobrescribir periodos cerrados.

### 5.4 Salida de una suscripción

Cuando una persona sale de una suscripción:

- Se registra su fecha de salida.
- Se revoca su acceso a los periodos futuros.
- Se conserva su historial.
- Se mantienen las obligaciones pendientes.
- Se conservan los pagos confirmados.
- Se registra quién autorizó o ejecutó la salida.
- El propietario continúa gestionando los saldos pendientes.

No se eliminan registros financieros históricos ni se reasignan silenciosamente.

---

## 6. Relación con proyectos y consolidación de costos

- **[Aprobado]** La relación suscripción-proyecto sirve para distribuir y presentar costos; no crea permisos.
- **[Aprobado]** Una suscripción puede estar relacionada con varios proyectos; el importe original no se duplica en los totales consolidados.
- **[Aprobado]** La salida de un proyecto no elimina automáticamente la participación en una suscripción; la salida de una suscripción no elimina la membresía del proyecto.
- **[Pendiente]** Cómo se combinan en un mismo periodo las asignaciones económicas a proyectos y los aportes individuales de participantes (si son dimensiones separadas que deben cuadrar entre sí o si una deriva de la otra).
- **[Pendiente]** Visibilidad y nivel de detalle de los datos financieros del proyecto mostrados a cada rol de proyecto y a cada rol de suscripción.
- **[Recomendación técnica]** Modelar por separado: relación de proyectos con la suscripción (presentación/distribución de costos) y obligaciones/aportes de participantes. No usar `subscriptions.project_id` ni `cost_distributions.project_id/user_id` como fuente de autorización.

---

## 7. Diseño técnico conceptual conjunto

No se cierra el esquema definitivo ni se escribe SQL en esta tarea. Las siguientes entidades son candidatas y deberán validarse antes de migrar.

| Entidad candidata | Propósito | Estado actual verificado |
| --- | --- | --- |
| `project_members` | Membresías vigentes de proyecto y rol (`owner`, `admin`, `collaborator`, `viewer`). | Existe; recibe escrituras directas del cliente. |
| `project_invitations` | Invitaciones de proyecto con estado, vencimiento, token hash y trazabilidad. | No existe. |
| `subscription_memberships` | Participantes de suscripción con rol independiente (`owner`, `manager`, `participant`, `reader`), fecha de alta/salida y estado. | No existe. |
| `subscription_invitations` | Invitaciones a suscripciones con rol, estado, vencimiento y token hash, separadas de las de proyecto. | No existe. |
| Relación `subscription_projects` | Vínculo 0..N entre suscripción y proyectos para distribución/presentación; sin efecto de autorización. | Hoy solo existe `subscriptions.project_id` opcional y único; los permisos de lectura se derivan de ese vínculo. |
| `provider_payments` o equivalente | Pagos reales al proveedor por suscripción y periodo. | No existe una entidad específica; `transactions` registra movimientos con importe inmutable, pero no modela periodo, estado de pago al proveedor y responsable con la semántica requerida. |
| `distribution_versions` / `period_distributions` | Versión de reglas del reparto y copia por periodo de facturación, con fecha efectiva y moneda. | No existe historial por periodo; `cost_distributions` guarda una asignación vigente sin versión histórica. |
| `participant_obligations` / `contributions` | Obligación y aporte individual por participante y periodo, con estado, fechas e historial de cambios. | No existe. |
| Auditoría de cambios | Registro de invitaciones, cambios de rol, salidas, transferencias, cambios de reparto, confirmaciones y correcciones. | `activity_log` existe solo para eventos de proyecto y lo escriben triggers; no cubre membresías de suscripción ni historial financiero. |
| Planes y límites | Capacidades configurables por cuenta/proyecto/organización y ámbitos de facturación. | No existe ninguna tabla ni entidad de planes. |

Reglas técnicas transversales recomendadas:

1. **Autorización en servidor:** RPC `SECURITY DEFINER` con `search_path` fijado, validación de `auth.uid()`, rol y estado; `REVOKE ALL FROM PUBLIC` y `GRANT EXECUTE` solo a los roles que correspondan. Funciones internas/worker solo para `service_role`/`postgres`.
2. **Transacciones atómicas:** invitaciones, aceptación, cambios de rol, salidas, transferencias, repartos, pagos y auditoría se confirman o revierten juntos. Bloqueos (`FOR UPDATE`) y restricciones únicas evitan carreras y dobles aceptaciones.
3. **Invitaciones con consentimiento:** token aleatorio de alta entropía, hash en base de datos, un solo uso, vencimiento y revocación válidos en servidor. Nunca crear membresía antes de `accepted`.
4. **Servicios comunes sin mezclar autorización:** pueden compartirse utilidades de token, identidad y enlace, pero las tablas, roles, RLS y estados de autorización de proyecto y suscripción permanecen separados.
5. **Mínimo privilegio:** revocar DML directo de `project_members` y `cost_distributions` cuando las RPC equivalentes estén implementadas y probadas; nuevas tablas de membresías/invitaciones sin escritura directa del cliente. Proteger correos y tokens; no exponerlos en listados, logs ni notificaciones.
6. **Privacidad:** mantener los grants columnales de `profiles`; resolver correos en servidor; evitar enumeración de cuentas y mensajes que distingan cuentas existentes. `search_profiles` solo devuelve `id` y `display_name` (límite 20), nunca correo.
7. **Finanzas:** separar pago al proveedor de aporte individual; conservar moneda original; no sumar monedas distintas; los repartos históricos no se sobrescriben; toda corrección es trazable. El cliente no borra comprobantes de Storage antes de confirmar la transacción: se usa la cola `storage_cleanup_jobs` y el worker `storage-cleanup` existentes.
8. **Activación controlada:** ninguna interfaz de Personas, participantes de suscripción o repartos históricos se habilita antes de que su backend, RLS/RPC y pruebas estén completos y validados. La pestaña «Personas» actual seguirá congelada hasta la fase correspondiente.

Restricciones, índices y RLS candidatas (conceptuales, sin SQL ni esquema definitivo):

- **Unicidad:** un solo `owner` vigente por proyecto y por suscripción; membresía vigente única por usuario/suscripción; invitación `pending` única por destinatario y ámbito; versión de reparto única por periodo y destinatario único dentro de una versión.
- **Índices candidatos:** `token_hash` único parcial para tokens vigentes; consultas por suscripción/periodo/estado; vencimientos de invitaciones; histórico por participante/periodo.
- **Integridad:** claves foráneas con acciones revisadas (sin cascadas financieras indiscriminadas desde `auth.users` o proyectos); coherencia de estados y fechas; importes/monedas válidos; inmutabilidad o trazabilidad del historial.
- **RLS/RPC:** tablas nuevas con RLS habilitada y sin DML directo del cliente; lectura mediante RPC/vistas acotadas o políticas que no expongan correos, tokens ni datos de terceros; listas indicativas de RPC en `docs/propuesta-gestion-personas-proyectos.md` §8 y `docs/propuesta-suscripciones-compartidas.md` §6.1.

---

## 8. Auditoría técnica y riesgos

Hechos verificados en el repositorio local. **Ningún riesgo de esta tabla está corregido por esta tarea documental.** Los riesgos específicos de notificaciones, recordatorios, entregas push y preferencias personales se documentan como NR1–NR14 en `docs/propuesta-notificaciones-y-recordatorios.md` §12 y no se duplican en esta tabla.

| ID | Hallazgo verificado | Impacto | Mitigación recomendada | Fase |
| --- | --- | --- | --- | --- |
| R1 | `authenticated` conserva `SELECT/INSERT/UPDATE/DELETE` en `project_members`; la RLS permite al owner insertar rol `owner` y al admin gestionar miembros no owner. `ProjectsRepository.addMember` hace `upsert` directo. | Alta: alta de miembros sin consentimiento, escalada o bypass del flujo de invitación desde PostgREST, aunque la UI esté congelada. | Implementar RPC atómicas de gestión/invitación; revocar DML directo cuando estén listas; conservar `SELECT` acotado; pruebas RLS por rol. | 1, 2 |
| R2 | No existen tablas de invitaciones de proyecto ni RPC de aceptación; no hay rutas `/invitations/:token`, pantallas de aceptación ni flujo de retorno. `authGuardRedirect` pierde el destino original. | Alto: no puede existir consentimiento verificable ni enlaces utilizables; al implementar se podría filtrar el token o perder la invitación. | Modelar `project_invitations`; RPC de crear/reenviar/revocar/previsualizar/aceptar; ruta segura con retorno permitido y sin logs de token. | 2, 8, 9 |
| R3 | No existen tablas, RLS ni RPC de membresías o invitaciones de suscripción. | Alto: los roles Owner/Manager/Participant/Reader no tienen soporte de autorización. | Crear modelo independiente de suscripciones, RLS/RPC propias y pruebas por rol y por recurso. | 3, 4 |
| R4 | La RLS local actual permite a cualquier miembro del proyecto leer `subscriptions` y `transactions`/`invoices` enlazados por `project_id`; `distributions_select` también deriva lectura de membresía del proyecto. `subscriptions` solo admite un `project_id` opcional. | Alto: contradice la independencia aprobada (miembro de proyecto obtiene detalles de suscripción sin rol de suscripción) y no modela varios proyectos relacionados. | Rediseñar RLS para que la autorización de suscripción provenga de membresías/roles de suscripción; exponer a miembros del proyecto solo la participación económica autorizada mediante vista/RPC acotada; relación 0..N sin permisos. | 3, 5, 7 |
| R5 | `profiles` tiene grants columnales sin `email` (verificado) y `search_profiles` solo devuelve `id`/`display_name`; no obstante no existe política de resolución de invitados ni proveedor de correo; la configuración local tiene `enable_confirmations = false` y redirects limitados a recuperación. | Medio/alto: enumeración de cuentas o aceptación con correo no verificado; bloqueo de enlaces profundos. | Resolución de correos en servidor, mensajes genéricos, verificación de correo en el entorno que se apruebe, redirects/deep links con allowlist; no imprimir tokens. Estado remoto no comprobado. | 2, 4, 8 |
| R6 | La transferencia de propiedad de proyecto tiene triggers (`guard_project_owner_change`, `sync_project_owner_change`) pero el owner anterior pasa siempre a `collaborator` y no existe RPC dedicada para proyecto ni para suscripción. | Medio: rol del anterior owner queda fijado sin aprobación; transferencia de suscripción sin operación atómica ni auditoría. | RPC atómica de transferencia en ambos sistemas, con bloqueo de filas, único owner, rol resultante aprobado y auditoría. | 7 |
| R7 | `cost_distributions.user_id` y los `owner_id` financieros no dependen de `project_members`; las cascadas de `cost_distributions`/`subscriptions`/`transactions` pueden borrar o dejar inmutables registros al retirar una persona o cuenta. | Alto: pérdida de historial financiero, participaciones huérfanas, saldos pendientes imposibles de gestionar. | Salida con fecha efectiva, revocación de acceso futuro, conservación de historial y obligaciones, gestión por owner; sin borrado ni reasignación silenciosa; bloqueo/resolución de dependencias. | 5, 6, 7 |
| R8 | `cleanup_project_before_delete()` borra `subscriptions` y `transactions` con `project_id = old.id` sin comprobar `owner_id` ni otros proyectos relacionados. | Alto: borrar un proyecto puede eliminar suscripciones o movimientos de otros propietarios y de otros proyectos. | Rediseñar el borrado de proyecto: resolver relaciones y participaciones; bloquear o requerir decisión explícita; limitar limpieza a filas propias y auditar. | 7 |
| R9 | `cost_distributions` acepta `INSERT/DELETE` directos; no hay unicidad por destinatario; `validate_distribution_sum` valida la suma vigente sin versionado por periodo. `saveDistribution` ejecuta `DELETE` + `INSERT` en llamadas separadas y no existe trigger/RPC que revalide al cambiar `subscriptions.amount`. | Alto: repartos parciales, duplicados, pérdida del reparto anterior, periodos históricos reescritos o inconsistentes con el importe. | RPC atómica con bloqueo; versiones por periodo y fecha efectiva; revocar DML directo; constraints de unicidad; pruebas de fallo y concurrencia. | 5 |
| R10 | El cliente (`deleteSubscription`/`deleteTransaction`) borra comprobantes con `_removeReceipts` antes del `DELETE` de base de datos, aunque ya existe la cola transaccional `storage_cleanup_jobs` y el worker `storage-cleanup`. | Alto: pérdida de comprobantes si falla el borrado en base de datos; estados parciales sin rollback. | No borrar objetos desde el cliente; borrar filas en transacción y dejar que el trigger/cola encolen la limpieza física con reintentos e idempotencia. | 5, 6, 7 |
| R11 | El resumen financiero actual suma importes sin agrupar por moneda y la UI los etiqueta como USD; no existe tabla de planes/entitlements ni límites de producto. | Medio: totales engañosos con monedas mixtas; intentar aplicar límites sin modelo aprobado. | Agrupar por moneda y conservar moneda original; mantener planes, precios y límites en fase posterior aprobada, sin inventar cifras. | 5, 11 |
| R12 | La pestaña «Personas» está congelada y las pruebas actuales fijan que no consulte `projectMembersProvider`; `DistributionScreen` no precarga el reparto vigente y no hay pantallas de participantes, aportes o periodos. | Medio: activar UI antes que backend daría una falsa sensación de seguridad; cambiar la prueba sin aprobación rompe el contrato actual. | Mantener el congelamiento; implementar y validar fases 1–8 antes de la fase 9; actualizar pruebas de forma deliberada y cubrir estados de error/permiso. | 9, 10 |
| R13 | No existe proveedor de correo en el repositorio (solo la Edge Function `storage-cleanup`); envío real de invitaciones no está disponible hoy. | Medio: el flujo de invitación por correo no puede completarse sin proveedor o enlace manual aprobado. | Decidir canal y proveedor en fase de producto; mientras tanto, soportar enlace manual si se aprueba y no prometer envío automático. | 2, 4, 8, 11 |
| R14 | No existe separación entre el pago real al proveedor y los aportes/obligaciones de participantes ni historial de aportes; `subscriptions`/`transactions` no modelan periodo, estado de pago al proveedor, responsable ni confirmación de aportes. | Alto: confusión contable, pérdida de obligaciones pendientes o de evidencia de pagos al salir una persona. | Entidades separadas por periodo, estados/fechas/historial, confirmación de aportes propios según rol y conservación al salir; gestión de saldos por el owner. | 5, 6 |

---

## 9. Plan de implementación por fases

La activación de interfaces ocurre siempre después de completar y validar los permisos backend correspondientes. Los nombres de archivos son candidatos futuros; **no se crean en esta tarea documental**.

El sistema transversal de Notificaciones y recordatorios tiene su propio plan de diez fases verificables en `docs/propuesta-notificaciones-y-recordatorios.md` §10; su especificación técnica no se reproduce aquí. En este plan general, la Fase 8 integra los avisos de invitaciones y cambios de membresía con ese sistema general (sin incluir tokens en los mensajes) y la Fase 10 incorpora las pruebas cruzadas de autorización, privacidad, recordatorios y entregas.

### Fase 1 — Seguridad de membresías y modelo de proyectos

- **Objetivo:** cerrar la escritura directa de `project_members` y disponer de operaciones atómicas de membresía de proyecto (cambio de rol, retiro básico) sin habilitar aún invitaciones ni UI.
- **Dependencias:** aprobación de reglas de retiro/dependencias y del rol del owner anterior (o bloqueo temporal de esos casos).
- **Entregables candidatos:** migración `<timestamp>_project_membership_security.sql`; pruebas SQL de roles/privilegios en `supabase/tests/`; actualización del repositorio/controlador de proyectos en fase backend.
- **Riesgos:** compatibilidad con clientes que llaman DML directo; carreras; romper el trigger de alta del owner. Mitigación: RPC `SECURITY DEFINER` atómicas, migración coordinada y pruebas de regresión.
- **Criterios de salida:** `INSERT/UPDATE/DELETE` directos denegados a `authenticated`; owner único protegido; admin no toca owner ni asigna owner; matriz de roles verificada en SQL; pruebas existentes sin regresiones.

### Fase 2 — Modelo de invitaciones de proyectos

- **Objetivo:** añadir `project_invitations` y RPC de crear, reenviar, revocar, previsualizar y aceptar invitaciones de proyecto; aceptación atómica con creación de membresía.
- **Dependencias:** Fase 1; decisión de duración/reenvío/canal/verificación; contrato de errores. Puede desarrollarse en paralelo con Fase 3 tras fijar servicios comunes de token.
- **Entregables candidatos:** migración `<timestamp>_project_invitations.sql`; pruebas SQL de estados, expiración, identidad y concurrencia; modelos/repositorio de invitaciones en Flutter (sin UI activada).
- **Riesgos:** token filtrado o reutilizado; doble aceptación; enumeración de correos. Mitigación: hash, un solo uso, bloqueo y transacción, mensajes genéricos.
- **Criterios de salida:** invitación no concede acceso hasta `accepted`; transiciones `pending/accepted/expired/revoked` verificadas; concurrencia y RLS por rol/ajeno aprobadas.

### Fase 3 — Modelo independiente de permisos de suscripciones

- **Objetivo:** crear `subscription_memberships` con roles Owner/Manager/Participant/Reader, RLS y RPC propias; eliminar la lectura automática de suscripciones derivada de la membresía de proyecto.
- **Dependencias:** matriz de suscripción aprobada; definición de visibilidad de datos de otros participantes (puede iniciarse con mínimo privilegio y ajustar después).
- **Entregables candidatos:** migración `<timestamp>_subscription_memberships.sql`; relación conceptual `subscription_projects` 0..N; pruebas SQL por rol y aislamiento; adaptación de consultas financieras para mostrar solo participación autorizada.
- **Riesgos:** regresión de lectura financiera en proyectos; discrepancias entre «Gestionar finanzas» de proyecto y roles de suscripción. Mitigación: vistas/RPC acotadas, pruebas de dos proyectos y usuarios.
- **Criterios de salida:** cuatro roles y matriz completa probados; ninguna membresía de proyecto concede acceso a suscripción; owner único; permisos de escritura solo por RPC/servidor.

### Fase 4 — Invitaciones y aceptación de participantes en suscripciones

- **Objetivo:** crear `subscription_invitations` y RPC de invitación/aceptación con consentimiento explícito y rol de suscripción.
- **Dependencias:** Fase 3; servicios comunes de token/identidad de Fase 2 (sin compartir tablas de autorización ni mezclar roles).
- **Entregables candidatos:** migración `<timestamp>_subscription_invitations.sql`; pruebas SQL de estados, roles, identidad, duplicados y concurrencia; integración backend de notificaciones/enlaces.
- **Riesgos:** mezclar roles de proyecto y suscripción; invitar a cuentas existentes o nuevas filtrando datos; dobles aceptaciones. Mitigación: tablas y roles separados, resolución en servidor, bloqueos y pruebas.
- **Criterios de salida:** solo Owner/Manager invitan; aceptación explícita crea membresía atómicamente; un miembro de proyecto sin invitación no obtiene acceso; auditoría registrada.

### Fase 5 — Distribuciones por periodo, pagos al proveedor y control de aportes

- **Objetivo:** separar pagos al proveedor de obligaciones/aportes de participantes; versionar repartos por periodo; aplicar cambios solo a periodos futuros; conservar moneda original.
- **Dependencias:** Fases 3 y 4; decisiones de reparto parcial, cierre de periodos y correcciones; definición de relaciones con proyectos.
- **Entregables candidatos:** migración `<timestamp>_finance_periods_and_contributions.sql`; RPC atómicas de reparto/periodo/aportes/pago; sustitución de `saveDistribution` y retiro de `_removeReceipts` cliente en `finance_repository.dart`; pruebas SQL y de widgets de finanzas.
- **Riesgos:** sobrescribir periodos históricos; mezclar monedas; borrar comprobantes antes de tiempo; conflictos con cambios locales sin commit en archivos de Finanzas. Mitigación: snapshots inmutables, RPC transaccionales, cola de Storage y coordinación de cambios locales.
- **Criterios de salida:** enero no cambia al modificar febrero/marzo; pagos y aportes se registran por separado; fallo deja estado anterior íntegro; resumen por moneda; pruebas de atomicidad, periodos y salida básica aprobadas.

### Fase 6 — Retiro seguro de miembros y participantes

- **Objetivo:** operaciones explícitas de salida/retiro en proyectos y suscripciones con dependencias y fechas efectivas.
- **Dependencias:** Fases 1–5; política aprobada para dependencias financieras y ejecución de salidas.
- **Entregables candidatos:** RPC de salida/retiro y consultas de dependencias; pruebas SQL de conservación de historial, obligaciones pendientes, accesos futuros y auditoría.
- **Riesgos:** pérdida de acceso a registros necesarios para saldar obligaciones; borrado/reasignación silenciosa; efectos cruzados entre proyecto y suscripción. Mitigación: separación de relaciones, fecha efectiva, owner gestiona saldos, sin cascadas financieras.
- **Criterios de salida:** salir del proyecto no elimina participación en suscripción ni viceversa; historial y obligaciones pendientes se conservan; accesos futuros revocados; actor que autorizó/ejecutó queda auditado.

### Fase 7 — Transferencia de propiedad y resolución de dependencias

- **Objetivo:** transferencia atómica de propiedad en proyectos y suscripciones; borrado de proyecto seguro frente a suscripciones relacionadas y dependencias financieras.
- **Dependencias:** Fases 3–6; decisión del rol del owner anterior y del borrado físico/lógico.
- **Entregables candidatos:** migración `<timestamp>_ownership_and_project_delete.sql`; RPC de transferencia de proyecto/suscripción; corrección de `cleanup_project_before_delete()`; pruebas SQL de owner único, borrado con varios proyectos y dependencias.
- **Riesgos:** borrar suscripciones o movimientos de otros dueños; doble owner; pérdida de reparto al eliminar proyecto. Mitigación: bloqueo y transacción, resolución previa de vínculos dudosos, pruebas de dos propietarios.
- **Criterios de salida:** transferencia deja un único owner y actualiza membresías/roles/auditoría; borrar proyecto no elimina datos de suscripciones ajenas sin decisión explícita; pruebas de dependencias en verde.

### Fase 8 — Autenticación, enlaces profundos y notificaciones

- **Objetivo:** abrir enlaces de invitación de ambos sistemas, conservar destino tras login/registro, validar verificación cuando aplique y notificar sin exponer tokens. La entrega de esos avisos (bandeja interna, push, preferencias, reintentos y resumen diario) se realiza mediante el sistema general de Notificaciones (`docs/propuesta-notificaciones-y-recordatorios.md`); el alta, la aceptación y la revocación de la invitación siguen siendo operaciones atómicas de dominio, no notificaciones.
- **Dependencias:** Fases 2 y 4; fases del sistema de Notificaciones necesarias para bandeja/entrega según el alcance que se active; decisión de proveedor de correo/verificación; allowlist y configuración de cada entorno aprobada (no modificar en esta tarea).
- **Entregables candidatos:** `lib/core/router/app_router.dart`; flujo de auth en `lib/features/auth/`; `lib/core/config/env.dart`; configuración de deep links Android/iOS/web y `supabase/config.toml` solo cuando se apruebe; eventos de dominio que encolan avisos en el sistema general sin tokens; pruebas de navegación/invitación.
- **Riesgos:** token en logs/URL; open redirect al conservar destino; choque con recuperación de contraseña; confundir la notificación con la aceptación de la invitación o mezclar preferencias personales con autorización. Mitigación: rutas internas permitidas, tokens fuera de logs, eventos de dominio atómicos, autorización validada en servidor y pruebas de router/deep link.
- **Criterios de salida:** invitado sin sesión vuelve a la invitación tras autenticarse; token inválido/vencido/revocado muestra estado seguro; notificación no contiene token ni correo de terceros; la entrega respeta bandeja/push/preferencias sin alterar roles; configuración documentada por entorno.

### Fase 9 — Interfaz de Personas y gestión de suscripciones

- **Objetivo:** habilitar UI de miembros/invitaciones de proyecto, participantes/invitaciones de suscripción, repartos por periodo y aportes, solo después de validar backend.
- **Dependencias:** Fases 1–8 completas y validadas; aprobación expresa para descongelar «Personas»; coordinación con cambios locales sin commit en archivos de Finanzas/auth.
- **Entregables candidatos:** `lib/features/projects/presentation/projects_screens.dart`; nuevas pantallas/widgets de suscripción y periodos; actualización de `test/widget/mvp_fixes_project_test.dart` solo al activar; pruebas de widgets móvil/escritorio y temas.
- **Riesgos:** regresiones por activar antes de tiempo; desbordes en 320/390 px; acciones visibles sin permiso; mensajes que prometan pagos automáticos o límites no aprobados. Mitigación: gating por rol, estados de error/permiso, pruebas responsive, lenguaje claro.
- **Criterios de salida:** UI usable en móvil/escritorio, claro/oscuro y teclado; roles y acciones correctas; reparto histórico visible por periodo; sin promesas de transferencia bancaria; pruebas existentes actualizadas deliberadamente.

### Fase 10 — Pruebas completas de seguridad, integridad financiera y experiencia

- **Objetivo:** validación integral previa a cualquier despliegue: RLS, RPC, concurrencia, historial financiero, deep links, UX y pruebas cruzadas de notificaciones, recordatorios y entregas definidas en `docs/propuesta-notificaciones-y-recordatorios.md` §11.
- **Dependencias:** Fases 1–9; fases del sistema de Notificaciones necesarias para los avisos que se activen y criterios de privacidad aprobados.
- **Entregables candidatos:** suites SQL de RLS/privilegios/concurrencia; pruebas de widgets y navegación; resultados de pruebas de recordatorios, entregas, tokens, preferencias y resumen diario del documento de Notificaciones; documentación de resultados en `docs/preproduccion.md` o documento de entrega cuando se ejecute; sin desplegar en esta tarea.
- **Riesgos:** cobertura insuficiente de casos cruzados (miembro de proyecto sin suscripción, participante sin proyecto, salida cruzada, varios proyectos, monedas mixtas, avisos a retirados, tokens filtrados o entregas duplicadas). Mitigación: matriz explícita de escenarios y pruebas negativas.
- **Criterios de salida:** todos los escenarios de §4, las matrices de §2–3 y los casos de notificaciones/recordatorios aplicables probados; cero acceso por herencia; periodos inmutables y monedas separadas; avisos de invitaciones sin tokens/correos; entregas sin duplicados bajo concurrencia/reintentos; ningún riesgo R1–R14 ni NR1–NR14 crítico abierto sin aceptación documentada; `flutter analyze` y pruebas en verde antes de solicitar despliegue.

### Fase 11 (posterior y condicional) — Planes comerciales, precios, límites y facturación

Esta fase queda fuera del plan principal de diez fases y solo se inicia con aprobación expresa de producto/negocio.

- **Objetivo:** aplicar límites y planes configurables solo si producto/negocio los aprueba.
- **Dependencias:** decisión de planes, precios, monedas, límites numéricos, ámbito (cuenta/proyecto/organización), pruebas, gracia y pasarela; proveedor de correo si se aprueba.
- **Riesgos:** inventar valores o acoplar límites a la UI; borrar datos al bajar de plan. Mitigación: límites en servidor, errores tipados, downgrade sin borrado, configuración sin recompilar app.
- **Criterios de salida:** solo valores aprobados; límites aplicados en transacción; sin precios ni cifras en código sin aprobación.

---

## 10. Decisiones aprobadas y pendientes

### 10.1 Aprobadas por producto

- Independencia entre membresía de proyecto y membresía de suscripción; la relación proyecto-suscripción solo distribuye/presenta costos y no concede permisos ni se hereda.
- Matriz de roles de proyecto (Owner, Admin, Collaborator, Viewer).
- Solo Owner/Admin invitan al proyecto; aceptación explícita; controles en servidor.
- Matriz de roles de suscripción (Owner, Manager, Participant, Reader).
- Reglas de control de suscripción: propietario responsable, gestor con permisos, participante consulta su parte/vencimientos/aportes, lector solo consulta; solo Owner/Manager invitan; aceptación explícita; suscripciones personales/compartidas sin proyecto.
- Separación entre pago al proveedor y aportes de participantes; la app no ejecuta transferencias ni pagos automáticos.
- Versiones históricas por periodo; cambios solo a periodos futuros con fecha efectiva; conservar pagos confirmados, aportes y obligaciones; moneda original sin sumar CRC y USD.
- Reglas de salida de suscripción: fecha de salida, revocación de acceso futuro, conservación de historial/obligaciones/pagos confirmados, registro de autorizador/ejecutor y gestión de saldos por el propietario.
- Escenarios de separación 1–6; la UI puede mostrar participación económica autorizada sin conceder acceso a la suscripción.
- Planes, precios, límites y facturación quedan para fase posterior.

Adiciones de producto (2026-12-19, se conservan sin retirar las decisiones anteriores):

- Tiempo (temporizador) sale de las funcionalidades principales de la primera versión y no se desarrolla ahora como módulo independiente; no se construye un sistema de alarmas que duplique funciones del dispositivo; no se eliminan tablas, columnas ni registros existentes; la medición de esfuerzo queda como posibilidad futura condicionada a necesidad demostrada.
- Notificaciones es un módulo funcional planificado y transversal, con prioridad frente a un temporizador independiente; distingue bandeja interna, push, recordatorios programados, resumen diario y preferencias personales; la bandeja interna conserva avisos aunque se desactive push.
- Las preferencias personales de notificación no son roles ni permisos de autorización; los permisos de proyecto y suscripción siguen siendo independientes.
- La programación de recordatorios debe tener respaldo del servidor; `flutter_local_notifications` se evalúa como complemento, no como sustituto; en Web/PWA los avisos programados dependen del servidor.
- `pg_net` queda pendiente de evaluación por su estado beta documentado; no se fijan versiones de paquetes sin comprobar compatibilidad con el Flutter del proyecto ni costos/cuotas sin documentarlos.

### 10.2 Recomendaciones técnicas

- Entidades candidatas y RPC atómicas descritas en §7 y en las propuestas.
- Revocar DML directo de `project_members` y `cost_distributions` cuando existan RPC equivalentes; nuevas tablas sin escritura directa del cliente.
- Reutilizar servicios técnicos de token/identidad sin compartir tablas de autorización ni roles.
- Usar la cola `storage_cleanup_jobs`/worker existente en lugar de borrar comprobantes desde el cliente.
- Separar `subscription_projects` y repartos por periodo de los aportes individuales.
- Rediseñar `cleanup_project_before_delete()` y las cascadas financieras antes de habilitar borrado masivo o retiros.
- Mantener «Personas» congelado y activar interfaces solo tras validar backend/RLS/pruebas.
- El detalle técnico de Notificaciones (fuentes, recordatorios, arquitectura candidata, modelo conceptual, seguridad, UX, pruebas, riesgos NR1–NR14 y plan de diez fases) está en `docs/propuesta-notificaciones-y-recordatorios.md` y no se duplica aquí; la programación de recordatorios y el resumen diario requieren respaldo del servidor y `pg_net` sigue pendiente de evaluación.

### 10.3 Pendientes de definición

- Privacidad y visibilidad de datos de otros participantes de una suscripción por rol; si el participante ve el total o solo su parte; acceso a comprobantes/referencias.
- Canal de invitación (correo, enlace manual, búsqueda por nombre o combinación), proveedor de correo, verificación exigida, duración, reenvíos, límites de tasa y política de reutilización de tokens.
- Estado adicional «rechazada», comportamiento ante invitaciones ignoradas o vencidas, invitación a alguien que ya es miembro y visibilidad/retención del historial de invitaciones.
- Si un `Reader` puede tener obligaciones asignadas y cómo se ejecuta/confirma un aporte (manual, por owner/manager, con comprobante).
- Cómo se combinan asignaciones a proyectos y aportes de participantes en un mismo periodo; reglas de cobertura (100 % o parcial), redondeo y cierre de periodos.
- Quién puede autorizar/ejecutar una salida de suscripción y cómo se liquidan saldos pendientes.
- Política de corrección de registros financieros históricos y baja lógica vs física; retención legal/contable.
- Alcance exacto de «Gestionar finanzas» del proyecto frente a las autorizaciones independientes de cada suscripción.
- Rol del owner anterior tras transferir un proyecto (hoy el trigger local lo fija en `collaborator`).
- Si se permite abandonar un proyecto, y reglas de dependencias al retirar miembros con registros financieros propios.
- Auditar en tablas dedicadas o extender `activity_log`; retención y visibilidad.
- Borrado/anonimización de cuentas y tratamiento de registros financieros históricos.
- Planes, precios, monedas, límites numéricos, ámbito cuenta/proyecto/organización, pruebas, gracia, prorrateo y pasarela.
- Estrategia de despliegue compatible con clientes existentes al revocar DML directo y coordinación con los cambios locales sin commit de Finanzas/autenticación.
- Decisiones pendientes de Notificaciones (valor por defecto de hora de aviso, alcance del resumen diario, silencios, reintentos, multi-dispositivo, retención, configuración Firebase/APNs/VAPID, `pg_net` y costos/cuotas) están en `docs/propuesta-notificaciones-y-recordatorios.md` §13.3 y no se duplican aquí.
- Reincorporación futura de Tiempo y eventual medición de esfuerzo asociada a tareas/proyectos solo si se demuestra necesidad; no se desarrolla ahora ni se usa como dependencia de Notificaciones.

---

## 11. Referencias verificadas

- `supabase/migrations/20261118000000_initial_schema.sql`: tablas de proyectos, miembros, finanzas, RLS base, triggers.
- `supabase/migrations/20261118000500_roles_and_profiles.sql`: guardrails de owner/admin y `is_project_owner`; triggers de transferencia.
- `supabase/migrations/20261118000100_progress_and_search.sql`: `search_profiles` y políticas de progreso.
- `supabase/migrations/20261118000300_garden_distribution_fixes.sql` y `20261118000600_distribution_delete_fix.sql`: validación de distribuciones.
- `supabase/migrations/20261123000100_delete_cleanup.sql`: `cleanup_project_before_delete`, `cleanup_subscription_before_delete`, `cleanup_transaction_before_delete`.
- `supabase/migrations/20261129000000_authenticated_table_grants.sql` y `20261130000000_least_privilege_hardening.sql`: grants y revocaciones de `authenticated`.
- `supabase/migrations/20261130000100_storage_cleanup_jobs.sql`, `20261130000200_storage_cleanup_schedule.sql` y `supabase/functions/storage-cleanup/index.ts`: cola y worker de limpieza de Storage.
- `lib/features/projects/domain/project.dart`, `lib/features/projects/data/projects_repository.dart`, `lib/features/projects/application/projects_controller.dart`, `lib/features/projects/presentation/projects_screens.dart`.
- `lib/features/finance/data/finance_repository.dart`, `lib/features/finance/domain/finance.dart`, `lib/features/finance/presentation/finance_screens.dart`.
- `lib/core/router/app_router.dart`, `lib/features/auth/`, `test/widget/mvp_fixes_project_test.dart`.
- `docs/propuesta-gestion-personas-proyectos.md`, `docs/propuesta-suscripciones-compartidas.md`, `docs/preproduccion.md`.
- `docs/propuesta-notificaciones-y-recordatorios.md`: referencia funcional y técnica de Notificaciones y recordatorios (modelo conceptual, riesgos NR1–NR14 y plan de diez fases).
- `supabase/migrations/20261118000000_initial_schema.sql`: `public.notifications`, `public.time_entries`, `public.tasks`/`task_occurrences` y políticas RLS base; `20261123000100_delete_cleanup.sql`: limpieza de notificaciones; `20261129000000_authenticated_table_grants.sql` y `20261130000000_least_privilege_hardening.sql`: grant y revocación de `INSERT` en `notifications`.
- `lib/features/notifications/data/notifications_repository.dart`, `lib/features/notifications/application/notifications_controller.dart`, `lib/features/notifications/presentation/notifications_screen.dart` (pantalla informativa); `lib/features/time/presentation/time_screen.dart` (modo mantenimiento, sin cambios en esta tarea).

---

## 12. Prioridades y decisiones de producto: Tiempo y Notificaciones

Esta sección se añade como decisión de producto aprobada el 2026-12-19, sin borrar, reescribir ni reinterpretar el historial de decisiones de §8–§10.

### 12.1 Tiempo: módulo suspendido en la primera versión

- **[Aprobado]** El temporizador (módulo Tiempo) sale de las funcionalidades principales de la primera versión y no se desarrolla ahora como módulo independiente.
- **[Aprobado]** No se construirá un sistema de alarmas que duplique funciones del dispositivo.
- **[Aprobado]** La medición de esfuerzo queda como posibilidad futura condicionada a necesidad demostrada. Si se reincorpora, se evaluará que el registro de esfuerzo se asocie directamente a tareas y proyectos.
- **[Aprobado]** No se eliminan tablas, columnas ni registros existentes; no se modifican `time_entries`, sus políticas, proveedores ni interfaces. Retirar la funcionalidad del alcance inicial no equivale a eliminar datos de la base de datos.
- **[No implementado / preservado]** La pantalla actual de Tiempo permanece en modo mantenimiento y los archivos existentes de Tiempo no se modificaron en esta tarea documental.

### 12.2 Notificaciones: módulo transversal planificado

- **[Aprobado]** Notificaciones es un módulo funcional planificado y transversal, con prioridad frente a un temporizador independiente. Su objetivo es avisar eventos que requieren atención aunque la aplicación esté cerrada.
- **[Aprobado]** Se distinguen bandeja interna, notificaciones push, recordatorios programados, resumen diario y preferencias personales. La bandeja interna conserva los avisos aunque el usuario desactive push.
- **[Aprobado]** Las preferencias personales de notificación no son roles ni permisos de autorización y no alteran las reglas de proyecto ni de suscripción.
- **[Aprobado]** Los eventos no se difunden a todos los miembros: la autorización del destinatario se valida en servidor y respeta la independencia entre proyecto y suscripción (§1 y §4).
- **[Aprobado]** La programación de recordatorios debe tener respaldo del servidor; `flutter_local_notifications` se evalúa como complemento de presentación/programación local donde la plataforma lo admita, no como sustituto. En Web/PWA los navegadores no ofrecen programación local fiable de avisos futuros o repetitivos.
- **[Pendiente]** `pg_net` no se adopta definitivamente: su documentación actual lo señala como beta y debe compararse con alternativas antes de decidir. No se fijan versiones de paquetes ni costos/cuotas sin verificar compatibilidad y planes reales.
- La referencia funcional y técnica completa, con fuentes, seguridad, modelo conceptual, UX, pruebas, riesgos NR1–NR14 y plan de diez fases, es `docs/propuesta-notificaciones-y-recordatorios.md`.

### 12.3 Relación con el plan general y las propuestas

- El plan de Notificaciones se ejecuta como plan propio de diez fases (`docs/propuesta-notificaciones-y-recordatorios.md` §10) y se coordina con las fases generales 8 (invitaciones/enlaces/notificaciones sin tokens) y 10 (pruebas cruzadas). No se duplica en §9 la especificación técnica de recordatorios, entregas, tokens ni resumen diario.
- Las invitaciones de proyecto y suscripción siguen siendo flujos de dominio con aceptación explícita; el sistema general de Notificaciones solo entrega sus avisos y nunca crea, acepta ni revoca invitaciones.
- Las propuestas de proyectos y suscripciones mantienen sus matrices y roles; las preferencias de notificación no se mezclan con la autorización.
