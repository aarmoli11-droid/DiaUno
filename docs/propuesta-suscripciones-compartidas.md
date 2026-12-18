# DíaUno — Propuesta: suscripciones compartidas entre proyectos

Fecha: 2026-12-18
Rama: `fix/preproduction-tools-and-auth`
Estado: **Propuesta funcional y técnica, no implementada.** Este documento no crea RPC, migraciones, tablas, políticas ni cambios de UI. Tampoco define precios ni planes comerciales.

---

## 1. Resumen ejecutivo

DíaUno ya registra una suscripción una sola vez (`public.subscriptions`) y modela su reparto mediante filas lógicas en `public.cost_distributions`, con tres modos (`amount`, `percent`, `equal`) y destinos exclusivos: un proyecto **o** una persona. La pantalla `DistributionScreen` calcula y guarda el reparto desde Flutter con `DELETE` + `INSERT` en dos llamadas separadas.

La propuesta convierte ese modelo en una **suscripción compartida entre varios proyectos** con estas garantías:

1. Un único registro de suscripción (un solo gasto), sin duplicar el importe en cada proyecto.
2. Distribuciones reemplazadas de forma **atómica** mediante una operación de servidor (RPC transaccional), nunca con `DELETE` + `INSERT` desde el cliente.
3. Reglas explícitas para **cambio de importe**: qué se recalcula, qué se bloquea y cuándo se crea una versión nueva en lugar de mutar la existente.
4. **Aislamiento** entre proyectos y entre usuarios: cada proyecto ve solo su parte; solo el propietario (o un rol autorizado, pendiente de aprobación) edita el reparto.
5. **Borrado seguro**: la eliminación lógica/DB y la limpieza de comprobantes en Storage no se ejecutan por separado desde el cliente.
6. Resumen financiero **sin mezclar monedas** en un total etiquetado como USD.

Principio rector: **las suscripciones y los movimientos son hechos financieros; las distribuciones son asignaciones derivadas y reemplazables, pero su reemplazo debe ser atómico y auditable.**

---

## 2. Situación actual verificada

### 2.1 Esquema

| Tabla / objeto | Hecho actual |
| --- | --- |
| `public.subscriptions` | `owner_id`, `project_id` opcional (`on delete set null`), `amount numeric(14,2) > 0`, `currency` de 3 caracteres, `billing_cycle`, `next_payment_date`, `status` (`active`, `paused`, `cancelled`), `is_shared boolean default false`, `created_by`. |
| `public.transactions` | Movimientos independientes con `project_id` y `subscription_id` opcionales. El importe es inmutable mediante el trigger `transactions_immutable_amount`. |
| `public.cost_distributions` | `source_type` (`subscription`/`expense`), `source_id` (UUID sin FK), destino exclusivo `project_id` **o** `user_id` (ambos con `on delete cascade`), `mode` (`amount`/`percent`/`equal`), `share_value numeric(14,4) > 0`. |
| `validate_distribution_sum()` | Trigger `distributions_validate_sum` en `INSERT`, `UPDATE` y `DELETE`: valida sumas por origen y modo, porcentajes, partes iguales y mínimo de 1 céntimo por parte. La última versión aplicada es la de `20261118000600_distribution_delete_fix.sql`. |
| Índices | `idx_distributions_source (source_type, source_id)`. No hay restricción única por destinatario dentro de un mismo origen. |
| Privilegios | `authenticated` puede `SELECT`, `INSERT` y `DELETE` en `cost_distributions`; `UPDATE` fue revocado en `20261130000000_least_privilege_hardening.sql`. |
| RLS | `distributions_select`: propietario del origen o miembro del proyecto destino (`can_read_project(project_id)`). `distributions_insert` y `distributions_delete`: únicamente propietario del origen. No validan que el proyecto destino sea accesible para quien inserta. |
| Suscripciones RLS | `subscriptions_select`: propietario o miembro del proyecto enlazado. `subscriptions_insert/update/delete`: solo `owner_id = auth.uid()`. `subscriptions_insert` no valida que `project_id` pertenezca a un proyecto accesible. |

### 2.2 Flujo actual en Flutter

- `lib/features/finance/data/finance_repository.dart`:
  - `saveDistribution(...)` ejecuta `.delete()` sobre todas las filas del origen y, en una segunda petición, `.insert(rows)`. **No es atómico.**
  - `listDistributions(...)` existe pero no se usa en ninguna pantalla.
  - `deleteSubscription(id)` consulta los `transactions.id` hijos, llama a `_removeReceipts(ids)` (borra objetos de Storage desde el cliente) y después borra la fila de `subscriptions`.
  - `deleteTransaction(id)` hace lo mismo con `_removeReceipts([id])` antes de borrar el movimiento.
- `lib/features/finance/presentation/finance_screens.dart`:
  - `SubscriptionFormScreen` permite editar el importe de una suscripción existente y conserva `project_id` y `currency` del registro; la moneda no se edita en el formulario y `project_id` no se elige en la UI.
  - `DistributionScreen` carga solo el importe y la moneda del origen; **inicia `_entries` vacío y no precarga la distribución existente**. Al guardar, reemplaza todo el reparto.
  - `_selectPeriod` y el filtro temporal son independientes de esta propuesta.
- `lib/features/finance/domain/finance.dart`:
  - `calculateDistribution(...)` reparte en céntimos para `equal` y redondea a 2 decimales para `percent`.
  - `FinanceSummary.from(items)` suma `amount` sin agrupar por moneda; `FinanceScreen` pasa `currency: 'USD'` al `_SummaryStrip`.
- `lib/features/shared/presentation/shared_screen.dart`: lista suscripciones y muestra el chip `Compartida` si `isShared`; no edita el reparto.
- Migración `20261123000100_delete_cleanup.sql`: `cleanup_subscription_before_delete()` borra distribuciones del origen, movimientos con ese `subscription_id` (disparando su propia limpieza), facturas y notificaciones; `cleanup_transaction_before_delete()` limpia facturas, distribuciones de gasto y notificaciones.
- Migración `20261130000100_storage_cleanup_jobs.sql` y `supabase/functions/storage-cleanup`: ya existe una cola transaccional (`storage_cleanup_jobs`) que encola objetos cuando desaparecen filas de `files` por `ON DELETE CASCADE`, y un worker que procesa los trabajos. El cliente sigue borrando comprobantes antes del borrado de la fila padre.

### 2.3 Limitaciones actuales que motivan la propuesta

1. El reemplazo del reparto puede quedar a medias o vacío si falla la segunda petición.
2. No hay unicidad por destinatario ni validación de pertenencia/consentimiento del destino.
3. Editar el importe de una suscripción no revalida las distribuciones existentes.
4. El borrado de comprobantes ocurre antes y fuera de la transacción de base de datos.
5. El resumen etiqueta como USD la suma de importes en monedas distintas.
6. El borrado de un proyecto puede eliminar en cascada participaciones de otros proyectos/personas y, por trigger, suscripciones con `project_id` igual al proyecto eliminado.

---

## 3. Propuesta funcional (UX)

### 3.1 Concepto

Una **suscripción compartida** es un único gasto recurrente (por ejemplo, una herramienta o servicio) que se imputa entre **varios proyectos** (y, si se decide mantener, también personas) según un reparto explícito. El gasto original no se duplica: cada proyecto ve su parte como una asignación derivada y el propietario conserva la visión completa.

### 3.2 Flujo de alta

1. **Nueva suscripción** (`/shared/subscriptions/new`): nombre, proveedor, importe, moneda, ciclo, próximo pago y interruptor `Compartida`.
2. Si `Compartida` está activo, tras guardar se abre el reparto:
   - Selección de **modo**: importe fijo, porcentaje o partes iguales.
   - Añadir **proyectos** (buscador limitado a proyectos donde el usuario tiene rol de propietario/admin; ver §7) y, si se aprueba, personas miembro.
   - Por cada participante: etiqueta, valor y **importe derivado** en la moneda de la suscripción.
   - Pie con tres cifras: **total de la suscripción**, **total asignado**, **pendiente de asignar**.
   - El botón `Guardar distribución` permanece deshabilitado si hay error de validación o mientras no exista al menos un participante.
3. Al guardar, una sola llamada al servidor reemplaza el reparto completo. La UI muestra confirmación y vuelve a `Compartidos`.

### 3.3 Edición de un reparto existente

- Al abrir un reparto ya guardado, la pantalla **debe precargar** modo y participantes (hoy no lo hace).
- Cambiar de modo o quitar participantes es un reemplazo completo, presentado como acción explícita: «Guardar distribución» con aviso de que se sustituirá el reparto anterior.
- Si la suscripción no es `Compartida`, la pantalla de reparto explica que debe activarse primero (o se muestra el estado vacío correspondiente).
- Los cambios se pueden cancelar sin efectos.

### 3.4 Visualización por proyecto

- En el detalle del proyecto o en finanzas filtradas por proyecto, el usuario ve **“Parte imputada”** de cada suscripción compartida: su importe derivado según el modo, no el importe total.
- La suscripción completa solo es visible para su propietario y para quien tenga permiso explícito.
- Etiquetas coherentes: «Compartida», «Parte en este proyecto: X», «Total de la suscripción: Y».
- No se crea un gasto nuevo en `transactions` para imputar la parte; el reparto es una vista lógica.

### 3.5 Cambio de importe desde la UI

- Al editar una suscripción compartida con reparto guardado, el formulario advierte que cambiar el importe afecta al reparto.
- El comportamiento exacto por modo se describe en §10 y §11. La UI debe mostrar el resultado antes de confirmar y bloquear el guardado cuando el reparto fijo deje de caber.

### 3.6 Requisitos transversales de UI

- Móvil (320/390 px), escritorio y tabletas sin desbordes; patrones visuales existentes de la app (tokens), temas claro y oscuro.
- Accesibilidad: foco por teclado visible, botones con etiqueta semántica, contraste suficiente; no depender solo del color para indicar errores o selección.
- Mensajes de error en español, concretos y sin filtrar detalles internos de base de datos.

---

## 4. Modelo de datos propuesto

### 4.1 Alternativa A (recomendada): reutilizar la estructura existente

Se conservan `public.subscriptions` y `public.cost_distributions` como núcleo, con refuerzos:

| Cambio conceptual | Motivo |
| --- | --- |
| Mantener `subscriptions` como cabecera única del gasto (`owner_id`, `amount`, `currency`, `billing_cycle`, `status`, `is_shared`, `project_id` opcional). | Un solo hecho financiero; no se duplica el gasto por proyecto. |
| Mantener `cost_distributions` como asignaciones derivadas (`project_id XOR user_id`, `mode`, `share_value`). | Ya existen modos, trigger de validación y RLS base. |
| Añadir unicidad lógica por `(source_type, source_id, project_id)` y `(source_type, source_id, user_id)`. | Evita duplicar el mismo participante en un reparto. |
| Añadir versión/auditoría del reparto (`distribution_versions` o `updated_at` + historial). | Poder auditar quién cambió qué y cuándo; el reparto vigente es el último. |
| Registrar revisión del importe (`subscription_amount_history` o `subscription_versions` con `amount`, `currency`, `effective_from`, `created_by`). | Historial de precio sin sobrescribir el pasado; insumo para recalcular/revisar. |
| Tabla puente `subscription_projects` si se formaliza la relación compartida con metadatos por proyecto (fecha de alta, estado, permiso de edición). | Hoy `cost_distributions` mezcla destino y porcentaje; separar relación y reparto simplifica RLS y borrado. Opcional según alcance. |
| `updated_at`/versión para concurrencia optimista en suscripción y reparto. | Evitar sobrescrituras entre pestañas/dispositivos. |

No se propone duplicar suscripciones ni movimientos por proyecto. Cada proyecto solo tiene su fila de participación o una vista derivada.

### 4.2 Alternativa B: crear una estructura nueva específica

Si el negocio exige periodicidad por proyecto, división de un mismo recibo en varios periodos, monedas distintas o historial contable completo, podría crearse un modelo nuevo:

- `shared_subscriptions` (cabecera),
- `subscription_versions` (términos e importe por vigencia),
- `subscription_shares` (participantes y modo/valor por versión),
- `subscription_allocations` (importes derivados liquidados por periodo, opcional).

Implicaciones: migración de datos existentes, nuevas políticas RLS, nuevos repositorios y pantallas, y convivencia con `subscriptions`/`cost_distributions` durante la transición. **No se recomienda empezar por aquí** si el requisito es repartir un gasto entre varios proyectos con la información actual. La Alternativa A entrega el valor con menor superficie de cambio.

### 4.3 Reglas de integridad propuestas

1. `owner_id` de la suscripción es el propietario único; `created_by` se conserva.
2. Solo se reparte si `is_shared = true` (validación en servidor; la UI lo refleja).
3. Cada participante es un proyecto **o** una persona, nunca ambos ni ninguno.
4. No se admiten participantes duplicados dentro del mismo reparto.
5. `mode = amount`: cada `share_value > 0` y `sum(share_value) <= amount`.
6. `mode = percent`: cada `0 < share_value <= 100`; suma `<= 100` (el resto queda «sin asignar» salvo que el producto decida exigir 100 %).
7. `mode = equal`: cada fila vale `1`; el importe se reparte en céntimos y cada parte debe ser al menos 1 céntimo.
8. Moneda única por suscripción y por reparto; no se convierte moneda implícitamente.
9. Los importes derivados se calculan en céntimos y se presentan redondeados a 2 decimales; el cálculo debe ser determinista.
10. No se admiten participantes cuyo proyecto esté eliminado/archivado (decisión de archivar: pendiente de aprobación) ni usuarios sin consentimiento o membresía vigente.

### 4.4 Moneda y resumen

- La suscripción y sus distribuciones comparten `currency`.
- El resumen de Finanzas **no debe sumar monedas distintas bajo la etiqueta «USD»**. Propuesta: agrupar por moneda (`Ingresos USD`, `Gastos EUR`, etc.) y mostrar totales solo por moneda; si se requiere una moneda base, introducir una tabla de tipos de cambio explícita con fecha y fuente (fuera de alcance de esta propuesta).
- Exportar CSV sigue mostrando la moneda real de cada fila.

---

## 5. Operaciones y secuencia propuesta

Todas las escrituras pasan por operaciones de servidor (RPC `SECURITY DEFINER` con `search_path` fijado, permisos mínimos y validaciones) ejecutadas en **una transacción**. Los nombres siguientes son conceptuales; no existen aún.

| Operación conceptual | Entrada | Efecto atómico |
| --- | --- | --- |
| `create_shared_subscription` | datos de suscripción + reparto opcional | Inserta cabecera; si hay participantes, inserta reparto validado; devuelve suscripción y reparto. |
| `replace_subscription_distribution` | `subscription_id`, `mode`, participantes, versión esperada opcional | Bloquea la suscripción, valida, reemplaza filas en una transacción y registra versión/historial. |
| `update_subscription_amount` | `subscription_id`, nuevo importe, política de ajuste, versión esperada | Actualiza importe con historial y aplica la política de §10; nunca deja el reparto inconsistente. |
| `remove_project_from_shared_subscription` | `subscription_id`, `project_id`, versión esperada | Elimina solo la participación de ese proyecto de forma atómica y audita. |
| `delete_subscription_atomic` | `subscription_id`, confirmación | Borra en transacción y encola la limpieza de Storage; no borra objetos desde el cliente. |
| `list_subscription_distribution` | `subscription_id` o `project_id` | Devuelve el reparto vigente (completo para el propietario; solo la parte propia para un proyecto). |

### 5.1 Secuencia: crear suscripción compartida con reparto

1. Cliente envía datos + lista de participantes.
2. Servidor autentica (`auth.uid()` no nulo).
3. Verifica que el solicitante puede crear la suscripción en su ámbito (`owner_id = auth.uid()`) y que los proyectos destino son accesibles/autorizados (ver §7).
4. Inserta cabecera con `is_shared = true`.
5. Valida el reparto completo (modo, duplicados, sumas, mínimo de céntimos, moneda).
6. Inserta filas de `cost_distributions` y versión inicial.
7. Confirma la transacción; si cualquier paso falla, no queda ni cabecera ni reparto.

### 5.2 Secuencia: reemplazar reparto

1. Bloquear la fila de suscripción (`SELECT ... FOR UPDATE`) para serializar cambios concurrentes.
2. Comprobar propietario/rol autorizado y `is_shared = true`.
3. Si se envía versión/`updated_at` esperado y no coincide, devolver conflicto.
4. Validar la propuesta completa contra el importe vigente y los destinos.
5. Sustituir las filas en la misma transacción (borrado e inserción lógicos) y registrar la nueva versión.
6. Devolver el reparto resultante. Ante cualquier error, el reparto anterior permanece intacto.

### 5.3 Secuencia: cambiar importe

1. Bloquear suscripción y leer reparto vigente.
2. Validar nuevo importe (> 0) y moneda (no cambia en la operación).
3. Aplicar la política de §10 según el modo del reparto; si requiere revisión, rechazar con un error tipado y no modificar nada.
4. Registrar revisión de importe y, si procede, actualizar/recalcular el reparto en la misma transacción.

### 5.4 Secuencia: borrar suscripción compartida

1. Bloquear la suscripción; verificar propietario.
2. Recopilar comprobantes/archivos asociados y **encolarlos** en `storage_cleanup_jobs` o confiar en el trigger de `files` al borrar las filas hijas.
3. Borrar en la transacción la suscripción (el trigger existente limpia distribuciones, movimientos e invoices/notificaciones).
4. La limpieza física de Storage la realiza el worker existente (`storage-cleanup`), nunca el cliente antes del `DELETE` de base de datos.

---

## 6. Atomicidad y concurrencia

### 6.1 Por qué no basta el flujo actual

`saveDistribution` hace:

1. `DELETE` de todas las filas del origen (autocommit).
2. `INSERT` de las nuevas (segunda transacción).

Si el segundo paso falla (red, RLS, trigger, error de validación), el reparto queda vacío o parcial. Además, dos clientes concurrentes pueden intercalar `DELETE`/`INSERT` y dejar una mezcla de repartos, o perder cambios silenciosamente.

### 6.2 Garantías de la operación atómica

- **Una sola transacción**: el RPC ejecuta borrado, inserción y actualización de metadatos dentro de la misma transacción de PostgreSQL. Si falla cualquier validación o escritura, hay rollback completo.
- **Bloqueo pesimista**: `SELECT ... FOR UPDATE` sobre la fila de `subscriptions` serializa repartos y cambios de importe de la misma suscripción.
- **Concurrencia optimista opcional**: parámetro de versión/`updated_at` esperado para detectar ediciones desde otra pestaña y responder conflicto sin sobrescribir.
- **Idempotencia**: para altas, aceptar una clave de idempotencia generada por el cliente y devolver el resultado existente si se reintenta; para reemplazos, el estado final deseado es naturalmente idempotente si se repite con la misma versión.
- **Restricciones como respaldo**: triggers y constraints siguen validando aunque alguien llame directamente a la tabla; no se confía únicamente en la UI.
- **Errores tipados**: validación de negocio, conflicto de versión, permiso denegado y límite de plan se distinguen para que la UI muestre el mensaje adecuado.
- **Sin efectos laterales parciales**: notificaciones, historial y auditoría se escriben en la misma transacción; la limpieza de Storage se encola en la misma transacción.

### 6.3 Pruebas de atomicidad propuestas

- Fallo simulado en la inserción de una fila: el reparto anterior sigue existiendo íntegro.
- Dos reemplazos concurrentes: uno gana, el otro recibe conflicto o se serializa correctamente.
- Cambio de importe incompatible con reparto fijo: no se modifica ni importe ni reparto.
- Repetición de la misma solicitud de alta con la misma clave de idempotencia: no duplica suscripción ni reparto.
- RLS: un usuario sin permiso no puede invocar la operación sobre una suscripción ajena.

---

## 7. RLS, permisos y aislamiento

### 7.1 Principios

- **Autorización en servidor**: la UI no es frontera de seguridad. Las operaciones RPC verifican `auth.uid()`, propiedad/rol y pertenencia de los destinos.
- **Mínimo privilegio**: el cliente lee lo necesario y escribe solo a través de operaciones acordadas. Cuando existan RPC de escritura, evaluar revocar `INSERT`/`DELETE` directos en `cost_distributions` (hoy permitidos) para que toda escritura pase por la operación atómica.
- **Aislamiento por proyecto**: un miembro de un proyecto participante no debe ver el reparto de otros proyectos ni la lista de personas ajenas. Puede ver su propia parte y, si se aprueba, el importe total de la suscripción y el porcentaje que representa.
- **Consentimiento en destinos de personas**: hoy `search_profiles` devuelve `id` y `display_name` de cualquier perfil que coincida (límite 20) y `distributions_insert` no comprueba relación con el destino. La propuesta exige que una persona destinataria sea miembro aceptado del proyecto/suscripción o haya aceptado una invitación; no se reparte a perfiles hallados por búsqueda sin consentimiento. Decisión de producto pendiente: si se mantienen personas como destino o solo proyectos.
- **Destinos de proyecto**: solo proyectos donde el solicitante tenga rol que autorice la gestión (propuesta: `owner` o `admin`, o al menos `owner`; ver §12). No basta conocer el UUID.

### 7.2 Política propuesta (conceptual)

| Actor | Leer suscripción | Leer reparto | Crear/editar suscripción | Reemplazar reparto | Borrar |
| --- | --- | --- | --- | --- | --- |
| Propietario del gasto | Sí | Sí (completo) | Sí | Sí | Sí |
| Admin de proyecto participante (si se aprueba) | Solo datos de la participación | Solo su parte | No | Solo su parte si se delega (pendiente) | No |
| Miembro no admin del proyecto participante | Solo su parte | Solo su parte | No | No | No |
| Usuario ajeno a proyectos y gasto | No | No | No | No | No |

Notas:

- La participación de un proyecto no concede permiso para editar la suscripción ni para ver otros participantes.
- El propietario del proyecto no adquiere por ello la propiedad del gasto de otra persona; la relación entre ambos debe definirse en la operación de alta (por ejemplo, exigir que sea su propio proyecto o un admin autorizado) y reflejarse en RLS.
- Para lecturas por proyecto, una vista/RPC que devuelva solo la participación propia evita exponer el reparto completo; si se consulta `cost_distributions` directamente, la política debe filtrar por `project_id = proyecto_del_usuario` y nunca devolver filas de otros proyectos.
- Las pruebas RLS deben cubrir: propietario, admin, colaborador, lector, ajeno, dos proyectos distintos, proyecto eliminado y usuario con sesión expirada/anónima.

### 7.3 RLS y borrado

- `cost_distributions.project_id` y `user_id` tienen `ON DELETE CASCADE`: al borrar un proyecto/persona desaparecen participaciones silenciosamente, pudiendo invalidar el reparto de otra persona. Propuesta: bloquear el borrado de proyecto/persona mientras existan participaciones activas que requieran decisión (reasignar o eliminar explícitamente) o convertir la baja en una operación auditada; no confiar en la cascada para finanzas compartidas.
- `cleanup_project_before_delete()` elimina suscripciones cuyo `project_id` coincide con el proyecto borrado, aunque pertenezcan a otro `owner_id`. Debe restringirse o revisarse antes de compartir suscripciones entre proyectos.

---

## 8. Borrado y ciclo de vida

### 8.1 Riesgo actual de `_removeReceipts` antes del `DELETE`

`deleteTransaction` y `deleteSubscription` llaman primero a `_removeReceipts`, que:

1. consulta `files` por `transaction_id`,
2. agrupa por bucket y ejecuta `storage.remove(...)` desde el cliente,
3. solo después borra la fila de base de datos.

Consecuencias:

- Si el `DELETE` posterior falla (error de red, RLS, trigger, timeout), **los comprobantes ya se perdieron** pero el movimiento/suscripción siguen existiendo.
- Si `_removeReceipts` falla a mitad entre buckets, no hay rollback y el borrado de base de datos no llega a ejecutarse; quedan objetos parcialmente eliminados.
- El cliente necesita permisos de borrado sobre objetos y conoce rutas que, con el endurecimiento y la cola de limpieza existente, ya no debería gestionar directamente.
- El trigger `files_enqueue_storage_cleanup` ya encola la limpieza cuando se borran filas de `files` en cascada, y el worker `storage-cleanup` trata el 404 como éxito. La propuesta es **confiar en la cola transaccional** y retirar el borrado cliente previo.

### 8.2 Diseño propuesto

1. La operación de borrado de suscripción/movimiento se ejecuta en una transacción de base de datos que elimina las filas (y sus hijas por triggers/cascadas).
2. La limpieza de objetos se encola en la **misma transacción** (trigger de `files` o encolado explícito), de modo que si el borrado hace rollback el trabajo también desaparece.
3. El worker procesa la cola con reintentos; si el objeto ya no existe (404), marca el trabajo como hecho.
4. La UI confirma indicando qué se elimina (movimientos hijos, reparto, comprobantes, notificaciones) y no adelanta el borrado de Storage.
5. Alternativa de baja lógica: si el negocio prefiere conservar historial, `status = 'cancelled'`/archivo en lugar de borrado físico; definir retención y quién puede purgar. Pendiente de aprobación.

### 8.3 Borrado de participantes y proyectos

- Quitar una participación debe ser una operación explícita y atómica (`remove_project_from_shared_subscription`), no una cascada accidental.
- Si se elimina un proyecto que participa en suscripciones compartidas, primero hay que resolver sus participaciones (bloqueo o reasignación). La UI debe listar las suscripciones afectadas antes de confirmar.
- Si se elimina una persona destinataria, igual lógica: no borrar filas de reparto en silencio; ofrecer reasignar/eliminar la participación con confirmación.

---

## 9. Aislamiento entre proyectos y multi-tenant

- **Un gasto, varias vistas**: la suscripción pertenece a un propietario; cada proyecto participante tiene una asignación. El proyecto nunca obtiene una copia editable de la suscripción.
- **Lecturas acotadas**: las consultas de un proyecto devuelven solo sus propias asignaciones; los totales del propietario son visibles solo para él/rol autorizado. No se exponen nombres de otros proyectos/personas participantes a un miembro que no los administra.
- **Escrituras acotadas**: modificar el reparto exige propiedad (o permiso explícito) y, para añadir un proyecto, acceso de gestión a ese proyecto. No se puede “inyectar” un reparto en un proyecto ajeno conociendo su UUID.
- **Exportaciones**: el CSV de Finanzas sigue incluyendo solo los movimientos visibles para el usuario; las asignaciones derivadas no crean filas de `transactions` en el proyecto destino (evita duplicar gastos y evita filtrar importes ajenos).
- **Pruebas de aislamiento**: dos usuarios/proyectos, consultas y RPC cruzadas, intento de añadir proyecto no accesible, intento de leer reparto completo desde un proyecto participante, intento de borrar suscripción ajena.

---

## 10. Cambio de importe

### 10.1 Comportamiento actual y problema

- `SubscriptionFormScreen` permite editar `amount` de una suscripción existente y `updateSubscription` actualiza la cabecera.
- `validate_distribution_sum()` solo se dispara al modificar `cost_distributions`; **no hay trigger ni RPC que revalide al cambiar `subscriptions.amount`**.
- Por tanto, tras bajar el importe, el reparto guardado puede superar el nuevo total hasta que alguien vuelva a abrir y guardar el reparto. Además, `DistributionScreen` no precarga lo existente, así que el usuario no ve el reparto vigente al editar.
- No existe historial de importes ni de repartos.

### 10.2 Política propuesta

El cambio de importe es una operación de servidor con una política explícita según el modo del reparto vigente:

| Modo | Nuevo importe | Comportamiento propuesto |
| --- | --- | --- |
| Sin reparto | Cualquiera `> 0` | Actualiza importe y registra revisión. |
| `percent` | Cualquiera `> 0` | Se conservan los porcentajes. El importe derivado se recalcula en céntimos; si hay resto por redondeo, se aplica la regla determinista existente (repartir céntimos sobrantes en orden estable de participantes) y se muestra vista previa antes de confirmar. |
| `equal` | Cualquiera `> 0` | Se recalcula el reparto en céntimos entre los mismos participantes. Si el nuevo importe no permite al menos 1 céntimo por parte, se rechaza sin cambios. |
| `amount` | Suma fija `<=` nuevo importe | Se conservan los importes fijos; el excedente queda como «pendiente de asignar» (o se exige cubrir el 100 % según decisión pendiente). El usuario lo ve antes de confirmar. |
| `amount` | Suma fija `>` nuevo importe | **Se rechaza el cambio de importe** con un error que indica cuánto hay asignado de más y solicita revisar el reparto. No se escala ni se recorta automáticamente. |

Reglas adicionales:

1. **No se cambia la moneda en la misma operación.** Si se necesita otra moneda, se crea una suscripción nueva (o una versión con nueva moneda sujeta a decisión) para no reinterpretar importes históricos.
2. El importe y el reparto se actualizan en la **misma transacción**; si el reparto resultante no es válido, no cambia nada.
3. Cada cambio registra una revisión (`amount`, `currency`, `effective_from`, `created_by`) y, si se recalcula, una versión de reparto con fecha. El historial no se sobrescribe.
4. La UI exige confirmación explícita cuando el cambio altera importes derivados o deja un excedente sin asignar.
5. Los movimientos históricos (`transactions`) no se reescriben; si el negocio necesita reflejar un cobro concreto con el importe anterior, se crea el movimiento correspondiente antes del cambio.

### 10.3 Alternativa de inmutabilidad estricta

Si se prefiere el patrón de `transactions.amount` inmutable, la edición de importe se modela como **cerrar la suscripción vigente y crear una nueva** con el nuevo importe y un reparto copiado/recalculado, enlazadas mediante un identificador de serie. Ventaja: historial natural. Desventaja: más registros y gestión de estado. Se deja como decisión pendiente de producto; la política de la tabla de §10.2 funciona con ambas.

---

## 11. Reutilizar/crear estructura y comportamiento si el importe difiere

### 11.1 Reutilizar o crear

| Situación | Decisión propuesta |
| --- | --- |
| Mismo servicio, mismo ciclo, misma moneda, solo cambia cómo se reparte entre proyectos | **Reutilizar** la suscripción y reemplazar su reparto de forma atómica. |
| Mismo servicio con cambio de importe | **Reutilizar** cabecera con política de §10; crear revisión de importe y recalcular o bloquear según modo. |
| Cambio de moneda | **Crear** una suscripción nueva (no reinterpretar importes) o una versión de moneda sujeta a decisión; nunca mezclar monedas en una cabecera. |
| Cambio de ciclo de facturación o proveedor distinto | Decisión pendiente; por defecto **crear nueva** si el cambio representa otro contrato, o versionar términos si se aprueba. |
| Dos proyectos tienen importes diferentes porque el contrato es distinto (facturación separada) | **Crear** una suscripción por contrato. No usar una suscripción compartida para fingir dos contratos. |
| Un proyecto solo debe pagar una parte distinta del mismo recibo | **Reutilizar** una sola suscripción y guardar la parte en `cost_distributions` (`amount`, `percent` o `equal`). |
| Se necesita historial contable detallado por periodo y asignación | Evaluar Alternativa B (`subscription_allocations`/versiones) antes de forzar `cost_distributions`. |

### 11.2 Comportamiento cuando el importe difiere

- **Diferencia entre el total y la suma asignada**:
  - Si `suma < total`: el resto se muestra como «Sin asignar». ¿Se permite guardar con resto? Propuesta: permitirlo solo con confirmación explícita, salvo que el producto exija cobertura del 100 % (pendiente de aprobación). Nunca ocultar el resto.
  - Si `suma > total`: error de validación; no se guarda nada.
- **Diferencia por redondeo** (porcentajes o partes iguales): el importe derivado se ajusta en céntimos con una regla determinista; la suma de partes coincide exactamente con el total cuando el reparto cubre el 100 %.
- **Diferencia tras cambiar el importe con reparto `amount`**:
  - Si el nuevo total es menor que la suma fija: bloquear el cambio de importe hasta que el usuario ajuste el reparto; no recortar proporcionalmente en silencio.
  - Si el nuevo total es mayor: conservar importes fijos y mostrar excedente sin asignar.
- **Diferencia porque un proyecto quiere un importe distinto al porcentaje pactado**: el usuario debe cambiar de modo o editar su participación; no se guardan dos verdades para el mismo participante.
- **Nunca** se modifica el importe de `transactions` ya registradas (trigger de inmutabilidad); un cambio de precio no reescribe el pasado.

---

## 12. Riesgos financieros identificados

### R1. `saveDistribution` hace `DELETE` + `INSERT` sin transacción

- **Dónde**: `lib/features/finance/data/finance_repository.dart`, método `saveDistribution`.
- **Riesgo**: pérdida del reparto vigente si falla la inserción; estados parciales visibles entre ambas peticiones; condiciones de carrera entre dos ediciones; el trigger de suma se evalúa fila a fila sobre un estado intermedio.
- **Impacto**: financiero y de confianza (partes sin asignar o asignaciones incompletas).
- **Mitigación propuesta**: RPC única `replace_subscription_distribution` en una transacción con bloqueo de la cabecera y validación completa antes de escribir (§5.2, §6).

### R2. Borrado de comprobantes (`_removeReceipts`) antes del `DELETE` de base de datos

- **Dónde**: `deleteTransaction` y `deleteSubscription` en `finance_repository.dart`; `_removeReceipts` consulta `files` y llama a `storage.remove` antes de borrar la fila.
- **Riesgo**: si el borrado en base de datos falla después, los comprobantes desaparecen mientras el movimiento/suscripción siguen existiendo; si el borrado de Storage falla a mitad, no hay rollback; el cliente ejecuta una operación no atómica con permisos de Storage.
- **Impacto**: pérdida de evidencia fiscal y estados inconsistentes entre Storage y base de datos.
- **Mitigación propuesta**: borrar solo en base de datos dentro de una transacción; dejar que el trigger `files_enqueue_storage_cleanup` / cola `storage_cleanup_jobs` y el worker `storage-cleanup` eliminen los objetos después, con reintentos e idempotencia (§8).

### R3. Resumen financiero en USD con monedas mixtas

- **Dónde**: `FinanceSummary.from` suma `amount` sin considerar `currency`; `FinanceScreen` invoca `_SummaryStrip(summary: summary, currency: 'USD')`. Los formularios permiten moneda distinta de USD en movimientos y suscripciones.
- **Riesgo**: ingresos/gastos/balance mostrados como USD aunque incluyan EUR u otras monedas; decisiones basadas en totales incorrectos. El CSV conserva la moneda real, pero el resumen general no.
- **Impacto**: reporte financiero engañoso.
- **Mitigación propuesta**: agrupar el resumen por moneda y mostrar totales separados; no etiquetar como USD una suma heterogénea. Si se requiere conversión, diseñar tipos de cambio explícitos con fecha/fuente y pruebas; no inventar una tasa fija. Actualizar pruebas de Finanzas para cubrir monedas mixtas.

### R4. Cambio de importe sin revalidar el reparto vigente

- **Dónde**: `updateSubscription` actualiza `subscriptions.amount`; `validate_distribution_sum()` solo actúa sobre `cost_distributions`; `DistributionScreen` no precarga el reparto.
- **Riesgo**: reparto fijo con suma superior al nuevo importe; usuario no ve el estado real al editarlo; sobrescritura silenciosa al guardar desde una pantalla vacía.
- **Impacto**: reparto inconsistente y pérdida de asignaciones.
- **Mitigación propuesta**: operación atómica de cambio de importe con política de §10 y precarga del reparto vigente en la UI.

### R5. Participaciones eliminadas en cascada y suscripciones borradas por proyecto

- **Dónde**: `cost_distributions.project_id/user_id` con `ON DELETE CASCADE`; `cleanup_project_before_delete()` borra suscripciones con `project_id = old.id` sin verificar `owner_id`.
- **Riesgo**: al borrar un proyecto/persona o una cuenta se pierden participaciones o suscripciones ajenas sin confirmación; repartos que dejan de cuadrar.
- **Impacto**: pérdida de datos financieros y posibles borrados de suscripciones de otro propietario.
- **Mitigación propuesta**: bloquear/reasignar participaciones antes de borrar; acotar el trigger de limpieza de proyecto a lo que corresponda; auditar borrados (§7.3, §8.3).

---

## 13. Decisiones respaldadas por la arquitectura vs pendientes de aprobación

### Respaldadas por la arquitectura y el código actuales

- Mantener una única fila de suscripción como hecho financiero y repartos derivados en `cost_distributions` (modelo ya existente).
- Sustituir `DELETE` + `INSERT` por una operación de servidor atómica y bloquear la cabecera durante el reemplazo.
- Mantener `transactions.amount` inmutable y no reescribir movimientos históricos por cambios de precio.
- Validar en servidor (RPC/trigger/constraint) y no confiar en la UI.
- Usar la cola `storage_cleanup_jobs` y el worker existentes para la limpieza de Storage en lugar del borrado previo desde el cliente.
- No sumar monedas distintas en un mismo total etiquetado como USD.
- Restringir RLS por proyecto/participación y evitar que conocer un UUID baste para escribir.

### Pendientes de aprobación de producto/negocio

- Si las personas siguen siendo destinatarias válidas o si el reparto se limita a proyectos.
- Quién puede editar el reparto: solo el propietario del gasto o también `admin` del proyecto participante.
- Si se permite guardar un reparto parcial (suma < total) con confirmación o se exige cubrir siempre el 100 %.
- Si el cambio de importe se hace sobre la misma suscripción con revisiones o cerrando y creando una nueva.
- Si se adopta la Alternativa A (reutilizar tablas) o B (estructura nueva con versiones/asignaciones).
- Política de borrado físico vs baja lógica/archivo y retención de historial.
- Tratamiento de comprobantes para miembros del proyecto que no son propietarios del gasto.
- Diseño de planes/límites (cantidad de proyectos por suscripción, participantes máximos, etc.) y cualquier precio: **no se define ninguno en esta propuesta**.
- Conversión de monedas con tipos de cambio y moneda base, si se requiere en el futuro.

---

## 14. Criterios de aceptación futuros (no ejecutados en esta rama)

1. Existe una única operación de servidor para reemplazar el reparto; una prueba demuestra rollback completo ante fallos y ausencia de estados parciales.
2. `saveDistribution` deja de hacer `DELETE` + `INSERT` desde el cliente; no quedan escrituras directas de reparto fuera de la operación atómica (o RLS/grants las impiden).
3. Cambiar el importe aplica la política por modo y nunca deja un reparto `amount` por encima del total.
4. La pantalla de reparto precarga el reparto existente y muestra pendiente de asignar.
5. Borrar suscripción/movimiento no elimina objetos de Storage antes de la transacción; la cola procesa la limpieza y los reintentos son idempotentes.
6. El resumen de Finanzas separa monedas y no etiqueta sumas mixtas como USD; pruebas con USD + otra moneda.
7. Pruebas RLS de aislamiento entre proyectos, usuarios y roles; pruebas de borrado de proyecto/persona con participaciones.
8. Documentación actualizada de UX, mensajes de error y migración aplicada solo tras aprobación (fuera de esta rama).

---

## 15. Referencias

- `lib/features/finance/data/finance_repository.dart` (`saveDistribution`, `deleteSubscription`, `deleteTransaction`, `_removeReceipts`, `listDistributions`).
- `lib/features/finance/domain/finance.dart` (`calculateDistribution`, `FinanceSummary.from`, `Subscription`, `Transaction`).
- `lib/features/finance/presentation/finance_screens.dart` (`SubscriptionFormScreen`, `DistributionScreen`, `_SummaryStrip`, `FinanceScreen`).
- `lib/features/shared/presentation/shared_screen.dart`.
- `supabase/migrations/20261118000000_initial_schema.sql` (tablas de finanzas, triggers y RLS).
- `supabase/migrations/20261118000300_garden_distribution_fixes.sql` y `20261118000600_distribution_delete_fix.sql` (`validate_distribution_sum`).
- `supabase/migrations/20261123000100_delete_cleanup.sql` (`cleanup_transaction_before_delete`, `cleanup_subscription_before_delete`, `cleanup_project_before_delete`).
- `supabase/migrations/20261130000000_least_privilege_hardening.sql` (privilegios de `cost_distributions`, etc.).
- `supabase/migrations/20261130000100_storage_cleanup_jobs.sql` y `supabase/functions/storage-cleanup/index.ts` (cola y worker de limpieza).
- `docs/preproduccion.md` (formato de referencia y estado de preproducción).
