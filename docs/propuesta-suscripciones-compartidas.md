# DíaUno — Propuesta: suscripciones compartidas y aportes entre participantes

Fecha: 2026-12-19 (actualizada con las decisiones aprobadas de colaboración)
Rama: `fix/preproduction-tools-and-auth`
Estado: **Propuesta funcional y técnica actualizada, no implementada.** Este documento no crea RPC, migraciones, tablas, políticas ni cambios de UI. Tampoco define precios, planes comerciales ni límites numéricos.

Referencias obligadas:

- `docs/modelo-colaboracion-y-permisos.md`: referencia conjunta de autorización, separación entre proyectos y suscripciones, matrices de roles, escenarios e historial financiero.
- `docs/propuesta-gestion-personas-proyectos.md`: gestión de personas y permisos por proyecto.
- `docs/propuesta-notificaciones-y-recordatorios.md`: referencia del sistema general de Notificaciones, recordatorios y preferencias personales.
- `docs/preproduccion.md`: contexto documentado de preproducción (no verificado en esta tarea).

Leyenda: **[Aprobado]**, **[Recomendación técnica]**, **[Pendiente]**, **[No implementado]**.

Hechos verificados en código y migraciones locales. El estado remoto de preproducción o producción no se comprobó y no se infiere de las migraciones locales.

---

## 1. Resumen ejecutivo

DíaUno ya registra una suscripción una sola vez (`public.subscriptions`) y modela su reparto mediante filas lógicas en `public.cost_distributions`, con tres modos (`amount`, `percent`, `equal`) y destinos exclusivos: un proyecto **o** una persona. La pantalla `DistributionScreen` calcula y guarda el reparto desde Flutter con `DELETE` + `INSERT` en dos llamadas separadas.

La propuesta actualizada convierte ese modelo en un sistema de **suscripciones compartidas con acceso propio**, independiente de los proyectos:

1. **Roles de suscripción independientes:** `Owner`, `Manager`, `Participant` y `Reader`, con matriz funcional aprobada.
2. **Invitaciones con aceptación explícita:** solo `Owner` y `Manager` invitan; nadie obtiene acceso por pertenecer a un proyecto.
3. **Relación con cero, uno o varios proyectos** solo para distribuir y presentar costos; no concede permisos ni duplica el importe original en totales consolidados.
4. **Separación entre pago al proveedor y aportes de participantes:** son dos hechos financieros distintos, con estados, fechas e historial propios. La aplicación registra y controla; no ejecuta transferencias bancarias ni pagos automáticos.
5. **Versiones históricas por periodo:** cada periodo de facturación conserva la copia de la distribución vigente; los cambios aplican a periodos futuros según fecha efectiva y no reescriben enero al cambiar febrero o marzo.
6. **Moneda original:** no se suman CRC y USD como una sola moneda ni se etiqueta una suma mixta como USD.
7. **Salida segura:** se registra fecha de salida y responsable, se revoca acceso futuro, se conserva historial, obligaciones pendientes y pagos confirmados; el propietario gestiona los saldos.
8. **Operaciones de servidor atómicas:** reemplazo de repartos, cambios de importe, invitaciones, confirmaciones y borrados se ejecutan en transacciones con RLS/RPC propias.

La separación completa y los seis escenarios aprobados se documentan en `docs/modelo-colaboracion-y-permisos.md` (§1, §4 y §5).

---

## 2. Situación actual verificada (repositorio local)

### 2.1 Esquema y RLS actuales

| Tabla / objeto | Hecho verificado |
| --- | --- |
| `public.subscriptions` | `owner_id` (FK a `auth.users` con `ON DELETE CASCADE`), `project_id` opcional único (`ON DELETE SET NULL`), `amount numeric(14,2) > 0`, `currency` de 3 caracteres, `billing_cycle` (`weekly`, `monthly`, `quarterly`, `yearly`), `next_payment_date`, `status` (`active`, `paused`, `cancelled`), `is_shared boolean default false`, `created_by`, `created_at`, `updated_at`. |
| `public.transactions` | Movimientos con `owner_id`, `project_id` opcional, `subscription_id` opcional, `type`, `amount`, `currency`, `payment_status`, `reference`, `occurred_on`; el importe es inmutable mediante el trigger `transactions_immutable_amount`. |
| `public.cost_distributions` | `source_type` (`subscription`/`expense`), `source_id` UUID sin FK, destino exclusivo `project_id` **o** `user_id` (ambos con `ON DELETE CASCADE`), `mode` (`amount`/`percent`/`equal`), `share_value numeric(14,4) > 0`. |
| `validate_distribution_sum()` | Trigger `distributions_validate_sum` validando INSERT/UPDATE/DELETE por origen y modo, según `20261118000300_garden_distribution_fixes.sql` y `20261118000600_distribution_delete_fix.sql`. Valida la suma vigente, no historial por periodo. |
| Índices / unicidad | `idx_distributions_source (source_type, source_id)`. No hay restricción única por destinatario dentro de un mismo origen ni versión por periodo. |
| Privilegios | `authenticated` conserva `SELECT`, `INSERT` y `DELETE` en `cost_distributions`; `UPDATE` fue revocado en `20261130000000_least_privilege_hardening.sql`. |
| RLS de suscripciones | `subscriptions_select`: `owner_id = auth.uid()` o miembro del proyecto enlazado (`can_read_project(project_id)`). `subscriptions_insert/update/delete`: solo `owner_id = auth.uid()`. **La lectura derivada de la membresía de proyecto contradice la independencia aprobada.** |
| RLS de movimientos/facturas | `transactions_select` y `invoices_select` permiten `owner_id = auth.uid()` o miembro del proyecto enlazado; escritura solo por `owner_id`. |
| RLS de distribuciones | `distributions_select`: propietario del origen o miembro del proyecto destino; `distributions_insert/delete`: propietario del origen. No valida pertenencia/consentimiento del destino ni que el proyecto destino sea accesible para quien inserta. |
| Tablas de colaboración de suscripciones | **[No implementado]** No existen `subscription_memberships`, `subscription_invitations`, relación multproyecto, periodos, versiones de reparto, pagos al proveedor separados ni aportes/obligaciones de participantes. |

### 2.2 Flujo actual en Flutter

- `lib/features/finance/data/finance_repository.dart`:
  - `saveDistribution(...)` ejecuta un `.delete()` sobre todas las filas del origen y, en una segunda petición, un `.insert(rows)`. **No es atómico.**
  - `listDistributions(...)` existe pero no se usa en ninguna pantalla.
  - `deleteSubscription(id)` consulta los `transactions.id` hijos, llama a `_removeReceipts(ids)` (borra objetos de Storage desde el cliente) y después borra la fila de `subscriptions`.
  - `deleteTransaction(id)` hace lo mismo con `_removeReceipts([id])` antes de borrar el movimiento.
- `lib/features/finance/presentation/finance_screens.dart`:
  - `SubscriptionFormScreen` permite editar el importe de una suscripción existente y conserva `project_id` y `currency`; la moneda no se edita y `project_id` no se elige en la UI.
  - `DistributionScreen` carga solo importe y moneda del origen; **inicia `_entries` vacío y no precarga la distribución existente**. Al guardar, reemplaza todo el reparto.
  - No hay pantallas para participantes de suscripción, invitaciones, pagos al proveedor, obligaciones/aportes por periodo ni versiones históricas.
- `lib/features/finance/domain/finance.dart`:
  - `calculateDistribution(...)` reparte en céntimos para `equal` y redondea a 2 decimales para `percent`.
  - `FinanceSummary.from(items)` suma `amount` sin agrupar por moneda; `FinanceScreen` pasa `currency: 'USD'` al `_SummaryStrip`.
- `lib/features/shared/presentation/shared_screen.dart`: lista suscripciones y muestra el chip `Compartida` si `isShared`; no gestiona participantes ni reparto.
- `test/widget/finance_editing_test.dart` contiene cambios locales sin commit que deben preservarse; no se tocó en esta tarea.
- `lib/core/router/app_router.dart`: no existe ruta de invitación o aceptación; `authGuardRedirect` pierde el destino original.
- No existe proveedor de correo en el repositorio; la única Edge Function es `supabase/functions/storage-cleanup/index.ts`.

### 2.3 Limitaciones actuales que motivan la propuesta

1. El reemplazo del reparto puede quedar a medias o vacío si falla la segunda petición.
2. No hay unicidad por destinatario ni validación de consentimiento/membresía de suscripción.
3. Editar el importe de una suscripción no revalida las distribuciones existentes.
4. El borrado de comprobantes ocurre antes y fuera de la transacción de base de datos.
5. El resumen etiqueta como USD la suma de importes en monedas distintas.
6. El borrado de un proyecto puede eliminar en cascada participaciones y suscripciones con `project_id` igual al proyecto eliminado, sin comprobar `owner_id`.
7. No hay modelo de acceso independiente por suscripción, aceptación explícita, historial por periodo ni separación entre pago al proveedor y aportes individuales.

---

## 3. Modelo funcional aprobado de suscripciones compartidas

### 3.1 Roles y matriz funcional

**[Aprobado]**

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

Responsabilidades:

- **Owner:** propietario responsable; conserva el control principal; único que cancela o transfiere la propiedad.
- **Manager:** administra la suscripción dentro de sus permisos (información, invitaciones, repartos) y puede confirmar aportes propios.
- **Participant:** consulta su parte, sus vencimientos y sus aportes; puede confirmar aportes propios; no modifica información, invitados ni repartos.
- **Reader:** acceso de consulta e historial, sin facultades de modificación ni confirmación de aportes.

### 3.2 Reglas aprobadas

- Solo **Owner** y **Manager** pueden invitar participantes.
- La participación exige **aceptación explícita**; invitar no concede acceso.
- Ser miembro de un proyecto no concede acceso a suscripciones relacionadas ni a otras suscripciones.
- El sistema admite suscripciones **personales y compartidas**, incluso sin vínculo con ningún proyecto.
- La relación con proyectos sirve para distribuir y presentar costos; no crea permisos.
- Las invitaciones pueden compartir servicios técnicos de token/identidad con las de proyecto, pero no tablas de autorización ni roles.
- Las interfaces no se activan antes de que los permisos backend, RLS y pruebas estén completos.

Quedan **[Pendientes]** los detalles de privacidad y visibilidad de los datos de otros participantes (nombres, importes, porcentajes, estados, comprobantes), si el participante ve el total o solo su parte, y el tratamiento de `Reader` respecto a obligaciones asignadas.

---

## 4. Experiencia funcional propuesta

### 4.1 Concepto y relación con proyectos

Una suscripción es un gasto recurrente con un propietario responsable; puede ser personal (sin proyecto) o compartida con participantes (personas) y estar relacionada con cero, uno o varios proyectos. La relación con proyectos se usa para imputar/presentar costos por proyecto sin duplicar el gasto original en totales consolidados.

Los seis escenarios aprobados (miembro de proyecto sin suscripción, participante sin proyecto, doble relación independiente, suscripción con varios proyectos, salida del proyecto conservando suscripción y salida de suscripción conservando proyecto) se describen en `docs/modelo-colaboracion-y-permisos.md` §4 y rigen toda la UX.

### 4.2 Alta y edición

1. **Nueva suscripción:** nombre, proveedor, importe, moneda, ciclo, próximo pago y tipo personal/compartida. Los proyectos relacionados son opcionales y múltiples; no otorgan acceso a nadie.
2. Si es compartida, el Owner/Manager invita participantes indicando rol y condiciones; la invitación queda pendiente hasta aceptación explícita.
3. La gestión de participantes (`Owner`/`Manager`) permite invitar, revocar/reenviar invitaciones pendientes, cambiar rol y gestionar salidas según las reglas aprobadas; los permisos se validan en servidor.
4. La gestión de repartos y periodos muestra la distribución vigente del periodo, su versión y los aportes/obligaciones; no se edita un periodo cerrado.
5. En proyectos relacionados, un miembro autorizado puede ver la **participación económica** del recurso compartido (por ejemplo, «Parte imputada»), sin acceso a la suscripción completa ni a datos de otros participantes.

### 4.3 Reparto, pagos y aportes

- La UI debe distinguir claramente:
  - **Pago al proveedor:** importe real, moneda, periodo, fecha, estado, responsable y referencia/comprobante.
  - **Aportes de participantes:** obligación individual del periodo, importe, moneda, porcentaje/regla, estado, fechas de registro/confirmación e historial.
- La UI de reparto debe precargar la distribución vigente (hoy no lo hace), mostrar total, asignado y pendiente de asignar, y confirmar explícitamente cuando deje importes sin asignar si producto lo permite.
- La UI no debe prometer ni simular transferencias bancarias o pagos automáticos: solo registra y controla la información.
- Los cambios de porcentajes o reglas muestran la fecha efectiva y advierten que no modifican periodos anteriores.

### 4.4 Salida y estados

- La salida de una suscripción pide confirmación, muestra la fecha efectiva, el historial que se conservará, las obligaciones pendientes y quién la autoriza/ejecuta.
- Tras la salida, el acceso a periodos futuros se revoca en servidor; el historial y los saldos pendientes quedan bajo gestión del propietario.
- La UI debe manejar estados de carga, error, permiso denegado, invitación vencida/revocada/ya aceptada y límites solo cuando existan valores aprobados.

### 4.5 Requisitos transversales

- Móvil (320/390 px), tableta y escritorio sin desbordes; patrones visuales existentes, temas claro y oscuro.
- Accesibilidad: foco por teclado visible, botones con etiqueta semántica, contraste suficiente y estados que no dependan solo del color.
- Mensajes de error en español, concretos y sin filtrar detalles internos de base de datos ni tokens.

---

## 5. Modelo de datos conceptual

No se escribe SQL ni se cierra el esquema definitivo. Las entidades son candidatas y requieren validación posterior.

### 5.1 Entidades candidatas

| Entidad candidata | Rol conceptual |
| --- | --- |
| `public.subscriptions` (existente) | Cabecera del gasto: propietario responsable, nombre, proveedor, importe, moneda, ciclo, estado. Se recomienda evaluar el rol de `project_id` actual y la relación multproyecto en tabla puente. |
| `public.subscription_memberships` (nueva) | Relación independiente usuario-suscripción con rol (`owner`, `manager`, `participant`, `reader`), estado, fechas de alta/salida, invitación de origen y auditoría. Un solo `owner` vigente. |
| `public.subscription_invitations` (nueva) | Invitaciones de suscripción con rol ofrecido, estado (`pending`, `accepted`, `expired`, `revoked`), vencimiento, `token_hash`, invitante, invitado (usuario o correo normalizado cuando aplique), aceptación/revocación y trazabilidad. Separada de `project_invitations`. |
| `public.subscription_projects` (nueva) | Relación 0..N entre suscripción y proyectos para distribución/presentación de costos. No contiene roles de acceso ni concede permisos. |
| `public.subscription_periods` (nueva/conceptual) | Periodo de facturación de una suscripción (fechas, estado abierto/cerrado, moneda) para agrupar pagos, distribución y aportes. |
| `public.provider_payments` (nueva/conceptual) | Pago real al proveedor: suscripción, periodo, importe, moneda, fecha de pago, estado, responsable del pago, referencia/comprobante. No equivale a aporte de participante. |
| `public.distribution_versions` / `public.period_distributions` (nuevas/conceptuales) | Regla/versión vigente y copia de la distribución por periodo (participantes y/o proyectos, modo, porcentaje/regla, importe derivado, moneda, fecha efectiva, creador). Enero queda inmutable aunque cambie febrero. |
| `public.participant_obligations` / `public.contributions` (nuevas/conceptuales) | Obligación y aporte individual: participante, periodo, importe asignado, moneda, porcentaje/regla aplicada, estado del aporte, fecha de registro, fecha de confirmación e historial de cambios. |
| Auditoría (`membership_events` / historial financiero) | Registro de invitaciones, cambios de rol, salidas, transferencias, cambios de reparto, confirmaciones y correcciones. Sin tokens ni correos de terceros en texto claro. |
| `plans` / `entitlements` (opcional, fase posterior) | Capacidades configurables; sin precios ni cifras hasta aprobación. |

### 5.2 Reglas de integridad propuestas

1. `owner_id` de la suscripción es el propietario responsable; existe un solo `owner` vigente por suscripción y la transferencia es atómica y auditada.
2. La membresía de suscripción tiene rol válido y no se duplica para el mismo usuario mientras esté vigente; una salida conserva historial y fecha efectiva.
3. Una invitación no crea membresía hasta `accepted`; la aceptación valida identidad, token, estado, vencimiento, rol y ausencia de membresía vigente en la misma transacción.
4. Recomendación de seguridad: el rol `owner` no se asigna por invitación; solo por creación o transferencia. La granularidad de qué roles puede invitar un `Manager` (por ejemplo, si puede invitar a otro `Manager`) queda pendiente si producto no la precisó.
5. La relación suscripción-proyecto es 0..N y no interviene en autorización; eliminar un vínculo no elimina la suscripción ni cambia roles.
6. Cada periodo conserva una copia de la distribución vigente; cambios de porcentaje/regla tienen fecha efectiva y no alteran periodos anteriores.
7. Pago al proveedor y aporte de participante son entidades distintas; un pago confirmado no se borra al salir una persona ni se confunde con un aporte individual.
8. Los importes conservan su moneda; no se convierten ni suman monedas distintas sin una política/tabla de tipos de cambio aprobada (fuera de alcance).
9. Los repartos aceptan solo participantes/relaciones con consentimiento o vínculo autorizado; nunca se usan perfiles hallados por búsqueda sin aceptación. La pertenencia a un proyecto no basta para acceder a una suscripción.
10. Las operaciones sensibles y el historial financiero se escriben en transacciones atómicas; las correcciones son trazables (no sobrescritura silenciosa).

### 5.3 Migración desde el esquema actual

- `cost_distributions` guarda hoy solo el reparto vigente y mezcla destino proyecto/persona; no tiene versión por periodo. **[Recomendación técnica]** conservar las tablas existentes como base de datos histórica mientras se introducen versiones por periodo y una proyección/vista de reparto vigente, o migrar a entidades específicas si se aprueba; no cerrar el esquema antes de validar los datos reales.
- `subscriptions.project_id` solo admite un proyecto; la relación multproyecto requiere tabla puente. Debe revisarse la RLS que hoy permite leer la suscripción completa a cualquier miembro del proyecto.
- `transactions` puede servir de base para movimientos, pero el pago al proveedor requiere periodo, estado, responsable y referencia con semántica propia; no debe confundirse con aportes. `transactions.amount` es inmutable por trigger y debe conservarse esa garantía.
- No se duplican suscripciones ni movimientos por proyecto: la imputación a proyectos es derivada y el importe original se cuenta una sola vez.

---

## 6. Operaciones de servidor, RLS, atomicidad y privacidad

Todas las escrituras pasan por RPC `SECURITY DEFINER` con `search_path` fijado, validación de `auth.uid()`, rol y estado, `REVOKE ALL FROM PUBLIC` y `GRANT EXECUTE` mínimo; las funciones internas/worker solo para `service_role`/`postgres`.

### 6.1 Operaciones conceptuales candidatas

| Operación | Actor autorizado | Efecto atómico |
| --- | --- | --- |
| `create_subscription` / `update_subscription` | Usuario autenticado como propietario / Owner o Manager | Crea o modifica cabecera, relaciones con proyectos y auditoría; no modifica periodos cerrados. |
| `invite_subscription_participant` | Owner o Manager | Valida rol, duplicados y límites; crea invitación `pending`, notificación y auditoría; no crea membresía. |
| `accept_subscription_invitation` | Invitado autenticado | Bloquea invitación, valida token/identidad/estado/vencimiento y crea membresía + estado `accepted` + auditoría en una transacción. |
| `revoke_subscription_invitation` / `resend_subscription_invitation` | Owner o Manager | Revoca o rota token/vencimiento; invalida el token anterior; audita. |
| `change_subscription_member_role` | Owner (y Manager según permisos aprobados) | Cambia rol sin tocar `owner`; bloquea fila; audita. |
| `remove_subscription_participant` / `leave_subscription` | Owner/Manager o autorización aprobada | Registra fecha de salida, revoca acceso futuro, conserva historial/obligaciones/pagos y registra autorizador; no borra ni reasigna en silencio. |
| `transfer_subscription_ownership` | Owner actual | Transfiere propiedad a miembro aceptado en una transacción; actualiza roles y audita. |
| `replace_period_distribution` / `replace_subscription_distribution` | Owner o Manager | Bloquea suscripción/periodo, valida destinatarios/reglas/sumas y versiona el reparto del periodo; conserva versiones anteriores. |
| `update_subscription_amount` | Owner o Manager | Cambia importe con fecha efectiva y política por modo; rechaza si deja inconsistente el reparto; registra revisión; no cambia moneda en sitio. |
| `record_provider_payment` | Owner o Manager | Registra pago real al proveedor por periodo con moneda, estado, responsable y referencia; no crea aporte individual. |
| `record_participant_obligation` / `confirm_own_contribution` | Owner/Manager; Participant solo la propia | Crea/actualiza obligaciones del periodo y confirma aportes propios según rol; conserva historial y estado; no ejecuta transferencias. |
| `cancel_subscription` | Solo Owner | Cancela la suscripción según política de baja/archivo; conserva historial y auditoría. |
| `get_subscription_share_for_project` | Miembro del proyecto con autorización para el dato | Devuelve solo la participación económica mínima del recurso compartido en ese proyecto; no expone la suscripción completa ni otros participantes. |

Las listas de campos, estados exactos de aportes y permisos finos de cada RPC quedan sujetos a las decisiones pendientes.

### 6.2 RLS y privilegios

- **[Aprobado]** La autorización de suscripción deriva de `subscription_memberships`/propietario y reglas de suscripción, nunca de `project_members`.
- **[Recomendación técnica]** Crear tablas nuevas con RLS habilitada y sin escritura directa para `authenticated`/`anon`; lectura solo mediante vistas/RPC acotadas o políticas que no expongan correos, tokens ni datos no autorizados.
- **[Recomendación técnica]** Rediseñar `subscriptions_select`, `transactions_select`, `invoices_select` y `distributions_select` para que la membresía del proyecto no conceda lectura de la suscripción completa. El proyecto debe acceder solo a la parte económica que le corresponde y esté autorizada.
- **[Recomendación técnica]** Cuando existan RPC atómicas de reparto, revocar `INSERT`/`DELETE` directos de `cost_distributions` y eliminar `saveDistribution` como escritura directa.
- **[Recomendación técnica]** Mantener grants columnales de `profiles` (sin `email`), resolver correos en servidor y devolver mensajes genéricos para evitar enumeración de cuentas. No exponer tokens en logs, notificaciones ni listados.
- **[Pendiente]** Privacidad/visibilidad de otros participantes; permisos exactos de lectura de comprobantes y datos financieros por rol.
- Los avisos de invitaciones, cambios de rol, vencimientos, pagos y aportes usan el sistema general de Notificaciones (`docs/propuesta-notificaciones-y-recordatorios.md`); las preferencias personales de notificación no son roles ni permisos de suscripción y no modifican la autorización descrita en §6.1–§6.2.

### 6.3 Concurrencia, idempotencia y pruebas

- Bloqueo pesimista (`FOR UPDATE`) de suscripción/periodo/invitación para serializar cambios y aceptaciones.
- Restricciones únicas (membresía vigente, invitación pendiente por destinatario, versión por periodo, destinatario único por reparto) como respaldo en base de datos.
- Errores tipados para conflicto de versión, permiso denegado, invitación inválida/vencida, periodo cerrado y límite alcanzado.
- Auditoría y notificaciones en la misma transacción; limpieza de Storage encolada en la misma transacción.
- Pruebas obligatorias: doble aceptación concurrente, dos reemplazos de reparto concurrentes, fallo en inserción con rollback completo, cambio de importe incompatible con reparto fijo, repetición idempotente y aislamiento entre usuarios/proyectos/suscripciones.

---

## 7. Distribuciones por periodo, importes y monedas

### 7.1 Distinción de hechos financieros

**[Aprobado]** El modelo distingue:

- **Pago al proveedor:** suscripción, periodo, importe, moneda, fecha de pago, estado, persona responsable del pago y referencia/comprobante si existe.
- **Aporte de participante:** participante, periodo, importe asignado, moneda, porcentaje/regla de reparto, estado, fecha de registro, fecha de confirmación e historial de cambios.

No se confunde una contribución con el pago al proveedor. La aplicación registra y controla; no ejecuta transferencias bancarias ni pagos automáticos.

### 7.2 Versiones por periodo y fecha efectiva

- Cada periodo conserva una copia de la distribución vigente (reglas, porcentajes/importes y participantes).
- Ejemplo aprobado: enero 25 %, febrero 40 %, marzo 40 %; el cambio de febrero no modifica enero.
- Las modificaciones se aplican a periodos futuros según la fecha efectiva aprobada; los periodos cerrados no se sobrescriben.
- Los pagos confirmados, aportes y obligaciones históricas se conservan; las correcciones son trazables (nueva versión/ajuste con referencia al original).
- Los importes mantienen su moneda original; no se suman CRC y USD como una sola moneda. El resumen general de Finanzas debe agrupar por moneda; si se requiere conversión, diseñar tabla de tipos de cambio explícitos (fuera de alcance).

### 7.3 Cambio de importe y consistencia del reparto

Se conserva la política técnica recomendada de la propuesta original:

| Modo | Nuevo importe | Comportamiento recomendado |
| --- | --- | --- |
| Sin reparto | Cualquiera `> 0` | Actualiza importe con revisión histórica. |
| `percent` | Cualquiera `> 0` | Conserva porcentajes; recalcula importe derivado en céntimos y muestra vista previa. |
| `equal` | Cualquiera `> 0` | Recalcula en céntimos entre los mismos participantes; rechaza si alguna parte queda por debajo de 1 céntimo. |
| `amount` | Suma fija `<=` nuevo importe | Conserva importes fijos; muestra excedente sin asignar (o exige cobertura según decisión pendiente). |
| `amount` | Suma fija `>` nuevo importe | Rechaza el cambio sin modificar nada y pide revisar el reparto. |

Reglas adicionales:

- El cambio de importe se aplica con fecha efectiva y no reescribe el pasado; los movimientos ya registrados no se reescriben.
- La moneda no se cambia en la misma operación; un cambio de moneda requiere una suscripción/versión nueva sujeta a aprobación.
- El importe y el reparto/periodo se actualizan en la misma transacción.
- La UI debe precargar la distribución vigente y mostrar el resultado antes de confirmar.
- Si se adopta inmutabilidad estricta, la edición de importe puede modelarse cerrando la suscripción vigente y creando una nueva con serie; queda **[Pendiente]**.

### 7.4 Salida de una suscripción

Al salir una persona:

- Se registra su fecha de salida.
- Se revoca su acceso a los periodos futuros.
- Se conserva su historial.
- Se mantienen sus obligaciones pendientes.
- Se conservan los pagos confirmados.
- Se registra quién autorizó o ejecutó la salida.
- El propietario continúa gestionando los saldos pendientes.

No se eliminan registros financieros históricos ni se reasignan silenciosamente. Queda **[Pendiente]** quién puede solicitar/autorizar la salida y el flujo exacto de liquidación.

---

## 8. Borrado, cancelación y limpieza de comprobantes

### 8.1 Riesgo actual de `_removeReceipts` antes del `DELETE`

`deleteTransaction` y `deleteSubscription` llaman primero a `_removeReceipts`, que consulta `files`, agrupa por bucket y ejecuta `storage.remove(...)` desde el cliente; solo después borra la fila de base de datos.

Consecuencias:

- Si el `DELETE` posterior falla (red, RLS, trigger, timeout), los comprobantes ya se pierden mientras el movimiento/suscripción siguen existiendo.
- Si el borrado en Storage falla a mitad, no hay rollback y la fila de base de datos puede quedar sin borrar.
- El cliente necesita permisos de borrado y conoce rutas que, con la cola transaccional existente, ya no debería gestionar directamente.
- El trigger `files_enqueue_storage_cleanup` ya encola la limpieza cuando se borran filas de `files` en cascada, y el worker `storage-cleanup` trata el 404 como éxito.

### 8.2 Diseño propuesto

1. La operación de borrado/cancelación se ejecuta en una transacción de base de datos que elimina las filas correspondientes según la política aprobada (física o lógica).
2. La limpieza de objetos se encola en la misma transacción (trigger de `files` o encolado explícito).
3. El worker procesa con reintentos e idempotencia; no se borran objetos desde el cliente antes del `DELETE`.
4. La UI confirma indicando qué se elimina/archiva (movimientos, reparto, comprobantes, notificaciones) y no adelanta el borrado de Storage.
5. **[Pendiente]** Baja lógica vs física de suscripciones/periodos y retención legal/contable. Cancelar una suscripción es una operación del Owner y no equivale a borrar su historial financiero.
6. **[Recomendación técnica]** Corregir `cleanup_project_before_delete()` para que no borre suscripciones ni movimientos de otros propietarios o de otros proyectos relacionados; el borrado de un proyecto debe resolver los vínculos y participaciones con decisión explícita.

---

## 9. Riesgos y auditoría técnica

El detalle consolidado está en `docs/modelo-colaboracion-y-permisos.md` §8. Los riesgos específicos de esta propuesta son:

| ID | Riesgo verificado | Impacto | Mitigación recomendada | Fase |
| --- | --- | --- | --- | --- |
| R4 | La RLS actual permite a un miembro de proyecto leer la suscripción enlazada, sus movimientos y facturas; `subscriptions.project_id` solo soporta un proyecto. | Alto: vulnera la independencia aprobada y no modela varios proyectos. | Autorización por `subscription_memberships`; relación `subscription_projects` sin permisos; vistas/RPC acotadas para participación económica del proyecto. | 3, 5, 7 |
| R3 | No existen tablas/RLS/RPC de membresías ni invitaciones de suscripción. | Alto: los roles Owner/Manager/Participant/Reader y la aceptación explícita no pueden aplicarse. | Crear modelo independiente, RLS/RPC propias y pruebas por rol/ajeno. | 3, 4 |
| R9 | `cost_distributions` acepta INSERT/DELETE directos, no tiene unicidad por destinatario ni versión por periodo. | Alto: repartos duplicados o parciales; imposibilidad de conservar enero al cambiar febrero. | Tablas de versiones por periodo/snapshot; constraints e índices; RPC atómica; revocar DML directo cuando esté lista. | 5 |
| R9 | `saveDistribution` hace `DELETE` + `INSERT` sin transacción; `updateSubscription` no revalida el reparto. | Alto: pérdida del reparto vigente, estados parciales, reparto fijo mayor que el importe. | RPC única con bloqueo y rollback; cambio de importe atómico con fecha efectiva y política por modo; precargar reparto en UI. | 5 |
| R14 | No hay separación entre pago al proveedor y aportes/obligaciones de participantes, ni historial de aportes. | Alto: confusión contable, pérdida de obligaciones pendientes y pagos al salir una persona. | Entidades separadas, estados/fechas/historial, conservación al salir y gestión de saldos por el propietario. | 5, 6 |
| R10 | `_removeReceipts` borra comprobantes del cliente antes del `DELETE`. | Alto: pérdida de evidencia fiscal si falla la base de datos. | Usar cola `storage_cleanup_jobs`/worker y borrar/encolar en la misma transacción. | 5, 6, 7 |
| R8 | `cleanup_project_before_delete()` borra suscripciones/movimientos por `project_id` sin verificar `owner_id`; cascadas de `cost_distributions` pueden eliminar participaciones. | Alto: pérdida de finanzas de otros propietarios/proyectos. | Rediseñar borrado de proyecto y vínculos; resolver/bloquear dependencias; auditoría; no confiar en cascadas. | 6, 7 |
| R11 | El resumen financiero suma monedas distintas y las etiqueta como USD. | Medio: reporte engañoso. | Agrupar por moneda; conservar moneda original; no convertir sin política aprobada. | 5 |
| R2, R13 | Sin proveedor de correo ni flujo de aceptación/rutas profundas. | Medio: invitaciones no utilizables o token expuesto. | Enlace manual/deep link seguro, ruta de aceptación con retorno y sin logs de token; proveedor de correo en fase posterior si se aprueba. | 4, 8 |
| R11, R13 | No hay planes ni límites aprobados. | Medio: riesgo de inventar cifras o bloquear funcionalidad. | Mantener planes/precios/límites en fase posterior condicional, configurables en servidor solo tras aprobación. | 11 |
| R12 | UI sin precarga de reparto ni gestión de participantes; cambios locales sin commit en Finanzas. | Medio: decisiones sobre datos incompletos y conflictos de integración. | Implementar UI solo tras backend; coordinar cambios locales antes de editar archivos. | 5, 9, 10 |

Ninguno de estos riesgos está corregido por esta actualización documental.

---

## 10. Decisiones aprobadas, recomendaciones y pendientes

### 10.1 Aprobadas por producto

- Independencia entre membresía de proyecto y acceso a suscripciones; relación con proyectos solo para distribuir/presentar costos, sin heredar permisos.
- Cuatro roles de suscripción (`Owner`, `Manager`, `Participant`, `Reader`) y matriz de permisos aprobada.
- Solo Owner y Manager invitan participantes; aceptación explícita; controles en servidor.
- Suscripciones personales y compartidas, incluso sin proyecto.
- Separación entre pago al proveedor y aportes de participantes; la app registra/controla, no ejecuta transferencias ni pagos automáticos.
- Versiones históricas por periodo; cambios futuros con fecha efectiva; conservación de pagos confirmados, aportes y obligaciones; moneda original sin sumar CRC y USD.
- Reglas de salida de suscripción: fecha de salida, revocación futura, conservación de historial/obligaciones/pagos, registro de autorizador/ejecutor y gestión de saldos por el propietario.
- Escenarios 1–6 de separación; visualización de participación económica autorizada sin conceder acceso a toda la suscripción.
- Planes, precios, límites y facturación en fase posterior.

### 10.2 Recomendaciones técnicas

- Mantener `subscriptions` como cabecera del gasto y añadir entidades separadas para membresías, invitaciones, relación multproyecto, periodos, pagos al proveedor, versiones de reparto y aportes.
- RPC atómicas `SECURITY DEFINER` con bloqueo, errores tipados, constraints únicas y auditoría transaccional.
- Revocar DML directo de `cost_distributions` cuando existan RPC; eliminar `saveDistribution` y `_removeReceipts` cliente.
- Rediseñar RLS de suscripciones/movimientos/facturas para que la membresía de proyecto no conceda lectura de la suscripción.
- Reutilizar servicios técnicos de token/identidad con invitaciones de proyecto sin compartir tablas de autorización ni roles.
- Usar la cola `storage_cleanup_jobs`/worker para limpieza física de comprobantes.
- Precargar el reparto vigente en la UI y mostrar desglose por periodo/moneda.
- Activar pantallas solo después de validar backend, RLS y pruebas.

### 10.3 Pendientes de definición

- Privacidad y visibilidad de datos de otros participantes por rol; si el participante ve el total o solo su parte; acceso a comprobantes/referencias.
- Canal de invitación (correo, enlace manual, búsqueda de nombre o combinación), proveedor de correo, verificación de correo, duración, reenvíos, límites de tasa y política de tokens.
- Estado «rechazada», invitaciones ignoradas/vencidas, invitación a alguien que ya es miembro y visibilidad/retención del historial de invitaciones.
- Si un `Reader` puede tener obligaciones asignadas; cómo se registran y confirman aportes (manual, con comprobante, aprobación del Owner/Manager).
- Cómo se combinan asignaciones económicas a proyectos y aportes individuales en un mismo periodo; cobertura del 100 % vs reparto parcial; redondeo; cierre/bloqueo de periodos.
- Quién autoriza/ejecuta una salida de suscripción y cómo se liquidan saldos pendientes.
- Política de correcciones financieras y baja lógica vs borrado físico; retención legal/contable.
- Alternativa de inmutabilidad estricta para cambios de importe (cerrar y crear nueva suscripción).
- Alcance de «Gestionar finanzas» del proyecto frente a los roles independientes de suscripción.
- Planes, precios, monedas, límites numéricos, ámbito cuenta/proyecto/organización, pruebas, gracia, prorrateo y pasarela.
- Estrategia de migración de `cost_distributions`/`subscriptions.project_id` y compatibilidad con clientes existentes.
- Coordinación con los cambios locales sin commit en Finanzas/autenticación.

---

## 11. Criterios de aceptación futuros (no ejecutados en esta rama)

1. Existen `subscription_memberships` e `invitaciones` con RLS/RPC propias; la matriz Owner/Manager/Participant/Reader se cumple en servidor y en pruebas SQL.
2. Solo Owner/Manager invitan; ninguna membresía se crea antes de `accepted`; invitaciones vencidas/revocadas/reutilizadas o de otro destinatario se rechazan.
3. Pertenecer a un proyecto no concede acceso a ninguna suscripción; los seis escenarios de separación están cubiertos por pruebas.
4. Pago al proveedor y aportes de participantes se registran por separado; los aportes propios pueden confirmarse según rol; la app no simula transferencias bancarias.
5. Cada periodo conserva su distribución vigente; cambiar febrero no modifica enero; los cambios aplican solo a periodos futuros con fecha efectiva; los importes mantienen moneda original y el resumen agrupa por moneda.
6. La salida de una suscripción conserva historial, obligaciones pendientes y pagos confirmados, revoca acceso futuro, registra autorizador/ejecutor y permite al Owner gestionar saldos; no hay borrado ni reasignación silenciosa.
7. Existe una operación atómica de reemplazo de reparto y cambio de importe; fallos y carreras dejan el estado anterior íntegro; `saveDistribution` directo desaparece y la RLS/grants impiden escrituras directas no autorizadas.
8. Borrar suscripción/movimiento o salir de una suscripción no elimina comprobantes antes de la transacción; la cola/worker procesan la limpieza con idempotencia.
9. `cleanup_project_before_delete()` y las cascadas no eliminan suscripciones/movimientos/participaciones de otros propietarios o proyectos sin decisión explícita.
10. La UI de suscripciones y periodos precarga el reparto vigente, funciona en móvil/escritorio y temas claro/oscuro, respeta permisos y solo se activa tras validar backend/RLS/pruebas.
11. Planes, precios y límites no se incorporan hasta la fase posterior con aprobación expresa.

---

## 12. Fases aplicables del plan integrador

El orden completo está en `docs/modelo-colaboracion-y-permisos.md` §9. Las fases 1–2 (proyectos) son dependencias técnicas de servicios comunes de token/identidad y no forman parte funcional de esta propuesta. Esta propuesta se implementa principalmente en:

| Fase integradora | Alcance en suscripciones |
| --- | --- |
| 3 | Modelo independiente de permisos, relación 0..N con proyectos y corrección de RLS heredada. |
| 4 | Invitaciones y aceptación de participantes. |
| 5 | Periodos, pagos al proveedor, versiones de reparto, aportes/obligaciones, atomicidad y monedas. |
| 6 | Salida segura de participantes y conservación de historial/saldos. |
| 7 | Transferencia de propiedad de suscripción y corrección de borrado de proyecto/dependencias. |
| 8 | Enlaces profundos, aceptación autenticada y notificaciones. |
| 9 | Interfaces de gestión de suscripciones, participantes, reparto y periodos. |
| 10 | Pruebas completas de seguridad, integridad financiera y UX. |
| 11 (posterior) | Planes, precios, límites y facturación solo con aprobación. |

---

## 13. Referencias

- `docs/modelo-colaboracion-y-permisos.md`.
- `docs/propuesta-gestion-personas-proyectos.md`.
- `docs/propuesta-notificaciones-y-recordatorios.md`.
- `docs/preproduccion.md`.
- `lib/features/finance/data/finance_repository.dart` (`saveDistribution`, `deleteSubscription`, `deleteTransaction`, `_removeReceipts`, `listDistributions`).
- `lib/features/finance/domain/finance.dart` (`calculateDistribution`, `FinanceSummary.from`, `Subscription`, `Transaction`).
- `lib/features/finance/presentation/finance_screens.dart` (`SubscriptionFormScreen`, `DistributionScreen`, `_SummaryStrip`, `FinanceScreen`).
- `lib/features/shared/presentation/shared_screen.dart`.
- `lib/core/router/app_router.dart`.
- `supabase/migrations/20261118000000_initial_schema.sql` (tablas de finanzas, triggers y RLS).
- `supabase/migrations/20261118000300_garden_distribution_fixes.sql` y `20261118000600_distribution_delete_fix.sql` (`validate_distribution_sum`).
- `supabase/migrations/20261123000100_delete_cleanup.sql` (`cleanup_transaction_before_delete`, `cleanup_subscription_before_delete`, `cleanup_project_before_delete`).
- `supabase/migrations/20261130000000_least_privilege_hardening.sql` (privilegios de `cost_distributions`, etc.).
- `supabase/migrations/20261130000100_storage_cleanup_jobs.sql`, `20261130000200_storage_cleanup_schedule.sql` y `supabase/functions/storage-cleanup/index.ts`.
