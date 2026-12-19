# DíaUno — Propuesta: sistema de Notificaciones y recordatorios personales

Fecha: 2026-12-19
Rama: `fix/preproduction-tools-and-auth`
Estado: **Propuesta funcional y técnica, no implementada.** Este documento es la referencia del sistema transversal de Notificaciones y recordatorios. No contiene SQL, DDL, migraciones, código, dependencias instaladas ni cambios de configuración. No define precios, cuotas, planes comerciales ni valores numéricos no aprobados.

Documentos relacionados:

- `docs/modelo-colaboracion-y-permisos.md`: autorización independiente de proyectos y suscripciones, decisiones de producto, prioridades generales y estado del módulo Tiempo (§12).
- `docs/propuesta-gestion-personas-proyectos.md`: invitaciones y membresías de proyecto.
- `docs/propuesta-suscripciones-compartidas.md`: suscripciones compartidas, repartos, pagos al proveedor y aportes.
- `docs/preproduccion.md`: contexto histórico de preproducción (no verificado en esta tarea).

Leyenda:

- **[Aprobado]**: decisión de producto o requisito aprobado explícitamente.
- **[Recomendación técnica]**: arquitectura o control propuesto, pendiente de implementación y validación.
- **[Pendiente]**: definición de producto, negocio, seguridad o infraestructura aún no cerrada.
- **[No implementado]**: hecho comprobado en el repositorio local; no existe todavía en código o migraciones locales.

Hechos verificados en código y migraciones locales. El estado remoto de Supabase/Firebase (preproducción o producción) no se comprobó y no se infiere de los archivos locales. Las preferencias de notificación son configuración personal de recepción: **no son roles ni permisos de autorización**.

---

## 1. Resumen ejecutivo

**[Aprobado]** Notificaciones es un módulo funcional planificado y transversal de DíaUno. Debe avisar a cada usuario sobre eventos que requieren su atención, incluso cuando la aplicación no está abierta.

El diseño distingue cinco conceptos que no deben confundirse:

1. **Bandeja interna:** historial persistente de avisos dentro de DíaUno; es la base funcional y conserva los avisos aunque el usuario desactive las notificaciones push.
2. **Notificaciones push:** transporte opcional de aviso al dispositivo mediante un proveedor externo; puede fallar, llegar tarde o no estar disponible y no sustituye a la bandeja interna.
3. **Recordatorios programados:** avisos personales con fecha/hora calculada para tareas, con opciones predefinidas o fecha/hora personalizada, y resumen diario opcional.
4. **Resumen diario:** compilación opcional de avisos pendientes o relevantes, con horario configurable por el usuario.
5. **Preferencias personales de recepción:** categorías, canales, horarios silenciosos, nivel de detalle, resumen diario y ajustes por proyecto. No conceden, amplían ni retiran autorización sobre datos.

La autorización de cada destinatario se valida en el servidor y respeta las relaciones independientes de proyectos y suscripciones descritas en `docs/modelo-colaboracion-y-permisos.md`. No todos los eventos se envían a todos los miembros de un proyecto o suscripción.

El plan de implementación de este módulo tiene diez fases verificables (§10) y se integra con el plan general sin duplicar su especificación. El módulo Tiempo está suspendido como funcionalidad principal y no es dependencia de Notificaciones (`docs/modelo-colaboracion-y-permisos.md` §12).

---

## 2. Objetivo y conceptos del módulo

### 2.1 Objetivo

Diseñar un sistema que:

- Genere avisos confiables ante eventos que requieren atención del usuario.
- Mantenga una bandeja interna consultable y filtrable dentro de la aplicación.
- Permita recibir push cuando la aplicación esté abierta, en segundo plano o cerrada, según plataforma y permisos del dispositivo.
- Programe recordatorios personales de tareas y un resumen diario opcional.
- Respete zona horaria, horarios silenciosos, preferencias por categoría/proyecto y estado real del recurso que origina el aviso.
- Evite duplicados, respete revocaciones de acceso y proteja información sensible.

### 2.2 Canales y responsabilidades

| Concepto | Persistencia / fuente | Función | Límite importante |
| --- | --- | --- | --- |
| Bandeja interna | Base de datos de DíaUno (PostgreSQL/Supabase). | Guarda cada aviso para el usuario, con categoría, título, cuerpo, destino seguro, estado leído/no leído y fechas. | No desaparece al desactivar push. El cliente solo lee y actualiza lo propio según RLS/privilegios vigentes. |
| Push | FCM como transporte candidato; tokens de dispositivo y entregas controlados por el servidor. | Presenta un aviso en el dispositivo mediante el sistema operativo o navegador. | Es best-effort; depende de permisos, conectividad, batería, sistema operativo y proveedor. No garantiza entrega ni orden. |
| Recordatorio programado | Configuración personal + evaluación del servidor. | Dispara un aviso en el momento configurado para una tarea o para el resumen diario. | En Web/PWA no se programa localmente a futuro de forma fiable; requiere respaldo del servidor. |
| Resumen diario | Preferencia personal + ejecución programada del servidor. | Prepara y entrega un compendio opcional a la hora configurada por el usuario. | No reemplaza avisos individuales que el usuario conserve en la bandeja. |
| Preferencias | Configuración personal por usuario. | Decide categorías, canales, silencio, resumen y detalle de presentación. | No concede acceso ni cambia roles; siempre se subordina a la autorización vigente. |

### 2.3 Fuera de alcance

- No se implementa ahora ningún módulo, tabla, política, migración, dependencia ni configuración.
- No se asume un proveedor de correo electrónico: el repositorio no lo contiene. El correo podrá ser otro canal futuro solo con aprobación y proveedor definido.
- No se asumen pagos, transferencias bancarias, alarmas del dispositivo ni temporizador independiente.
- No se define todavía el esquema definitivo ni los valores operativos (reintentos máximos, retención, cuotas, costos).

---

## 3. Fuentes de notificación

**[Aprobado]** Las fuentes se agrupan en cuatro categorías funcionales. Los ejemplos son eventos candidatos: la lista exacta de plantillas, textos y destinatarios queda **[Pendiente]** de definición detallada.

### 3.1 Categoría A — Tareas

- Fecha y hora de vencimiento.
- Recordatorios personalizados.
- Cambios relevantes en tareas asignadas (por ejemplo, reasignación o cambio de fecha que afecte al responsable).
- Tareas vencidas o próximas a vencer.

### 3.2 Categoría B — Proyectos

- Fechas importantes.
- Eventos relevantes.
- Cambios que requieran atención.
- Actividad relacionada con las responsabilidades del usuario.

### 3.3 Categoría C — Finanzas y suscripciones

- Vencimientos de suscripciones.
- Pagos al proveedor.
- Aportes individuales pendientes.
- Aportes confirmados.
- Cambios relevantes en repartos.
- Obligaciones que requieran atención.

### 3.4 Categoría D — Colaboración

- Invitaciones de proyectos.
- Invitaciones de suscripciones.
- Aceptación o revocación de invitaciones.
- Cambios de roles y membresías.
- Transferencias de propiedad.

### 3.5 Reglas de destinatarios y autorización

1. **No hay difusión automática a todos los miembros.** El servidor calcula destinatarios según el evento, la relación vigente, el rol y la responsabilidad; no se limita a “todos los que ven el proyecto/suscripción”.
2. La autorización de suscripciones deriva de `subscription_memberships`/propietario y reglas de suscripción; la de proyectos deriva de `project_members`. Una relación no concede la otra.
3. La membresía de proyecto no autoriza avisos con detalle financiero de suscripciones ajenas; la participación en una suscripción no autoriza avisos internos del proyecto relacionado.
4. Antes de **crear** un aviso y antes de **enviar** una entrega se verifica que el destinatario siga teniendo autorización vigente y que el recurso origen siga existiendo en estado válido.
5. Una persona retirada de un proyecto o suscripción deja de recibir avisos derivados de esa relación. No se usan listas de destinatarios cacheadas para saltarse la revocación.
6. Las preferencias personales nunca amplían el conjunto de destinatarios ni conceden acceso. Si el usuario desactiva push, la bandeja interna conserva los avisos que le correspondan.
7. Los avisos de invitaciones son eventos de negocio distintos del sistema general de Notificaciones: la invitación y su aceptación viven en sus tablas/RPC atómicas; el sistema general solo entrega el aviso por bandeja/push y nunca crea, acepta ni revoca una invitación.

---

## 4. Recordatorios personales, resumen diario y preferencias

### 4.1 Recordatorios de tareas

**[Aprobado]** Cada usuario configura sus propios recordatorios para tareas. Opciones iniciales documentadas:

| Opción | Semántica |
| --- | --- |
| A la hora establecida | Aviso en la fecha/hora de vencimiento o en la hora configurada cuando la tarea solo tiene fecha. |
| 15 minutos antes | Relativo al vencimiento. |
| 30 minutos antes | Relativo al vencimiento. |
| 1 hora antes | Relativo al vencimiento. |
| 1 día antes | Relativo al vencimiento. |
| Fecha y hora personalizada | Fecha/hora concreta elegida por el usuario; debe ser anterior o pertinente al vencimiento según validación que se defina. |

Reglas aprobadas:

- Cuando una tarea tiene fecha pero **no hora definida**, el usuario debe poder configurar la hora de aviso. El valor por defecto queda **[Pendiente]**.
- El usuario controla sus preferencias; se pueden configurar por categoría, por proyecto y por horario silencioso.
- Los recordatorios respetan la zona horaria del usuario y el estado del recurso que origina el aviso.
- Si la tarea se completa, cancela o elimina, el sistema revisa y cancela los recordatorios futuros que ya no correspondan.
- Si cambia la fecha/hora de la tarea, se actualizan los recordatorios pendientes sin duplicar envíos ni dejar avisos de la fecha anterior.
- Si el usuario cambia de zona horaria, los recordatorios futuros deben recalcularse respecto a la nueva zona sin duplicar avisos ya emitidos.
- Las tareas recurrentes tienen ocurrencias con estado y fecha propias en el modelo vigente (`task_occurrences`); la relación recordatorio–tarea/ocurrencia y el tratamiento de ocurrencias futuras queda **[Pendiente]** de detalle, sin asumir que un recordatorio de la serie aplique a todas las ocurrencias.

### 4.2 Resumen diario opcional

- El usuario puede activarlo o desactivarlo y configurar su horario.
- Respeta zona horaria, horarios silenciosos, preferencias de categoría y estado de los recursos incluidos.
- Debe resolverse **[Pendiente]** si incluye solo no leídos, próximos vencimientos, ambos o un resumen configurable; qué ocurre con un día sin elementos; y si el resumen conserva su propia copia en la bandeja.
- No debe duplicar innecesariamente avisos críticos ya emitidos; la política de agrupación queda pendiente.

### 4.3 Horarios silenciosos y preferencias

- Horarios silenciosos por usuario, con zona horaria y días de la semana; el comportamiento exacto durante silencio (retrasar hasta el fin del silencio, agrupar en resumen o suprimir un aviso no crítico) queda **[Pendiente]**.
- Preferencias por categoría (tareas, proyectos, finanzas/suscripciones, colaboración) y por proyecto.
- Preferencia de canal: bandeja siempre disponible; push activable/desactivable; resumen diario opcional.
- Nivel de detalle del contenido para notificaciones, orientado a evitar datos financieros sensibles en pantalla bloqueada.
- Las preferencias no son roles: no modifican RLS, RPC de autorización ni matrices de permisos. Los avisos de seguridad/invitaciones que el producto considere obligatorios en bandeja deben seguir las reglas que se aprueben, sin convertirse en un mecanismo de acceso.

---

## 5. Estado actual verificado (repositorio local)

### 5.1 Tabla `public.notifications` existente

Verificada en `supabase/migrations/20261118000000_initial_schema.sql`:

| Aspecto | Hecho verificado |
| --- | --- |
| Columnas | `id uuid` PK; `user_id uuid not null` FK a `auth.users(id)` con `ON DELETE CASCADE`; `category text not null` con `CHECK` en `('task','agenda','finance','project','system')`; `title text not null`; `body text not null default ''`; `target_type text`; `target_id uuid`; `is_read boolean not null default false`; `created_at timestamptz not null default now()`; `read_at timestamptz`. |
| Índice | `idx_notifications_user (user_id, is_read, created_at desc)`. |
| RLS | Habilitada. `notifications_select`: `user_id = auth.uid()`; `notifications_update`: `using` y `with check` con `user_id = auth.uid()`; `notifications_delete`: `user_id = auth.uid()`. No existe política de `INSERT`. |
| Privilegios | `authenticated` recibió `SELECT/INSERT/UPDATE/DELETE` en `20261129000000_authenticated_table_grants.sql`, pero `20261130000000_least_privilege_hardening.sql` revocó `INSERT` en `notifications`. El test `supabase/tests/security_hardening_test.sql` confirma que el cliente puede leer/actualizar/borrar lo propio y no insertar. |
| Escritura de servidor | **[No implementado]** No se encontró trigger, función de migración ni Edge Function que inserte filas en `notifications`. La única Edge Function existente es `storage-cleanup`. Por tanto, la tabla existe como bandeja potencial, pero hoy no hay generador de avisos en el flujo verificado. |
| Limpieza existente | `cleanup_transaction_before_delete`, `cleanup_subscription_before_delete` y `cleanup_project_before_delete` (en `20261123000100_delete_cleanup.sql`) borran filas de `notifications` por `category = 'finance'` o `'project'` y `target_id` del origen, sin FK hacia ese destino. No hay limpieza equivalente verificada para avisos de tareas/agenda. |
| Modelo ausente | No existen tablas verificadas de preferencias, dispositivos, entregas ni recordatorios de tareas. Tampoco hay claves de idempotencia ni estados de entrega en `notifications`. |

### 5.2 Código Flutter actual

- `lib/features/notifications/data/notifications_repository.dart`: `AppNotification` y `NotificationsRepository` con `list()` (consulta `notifications` propias, orden descendente, límite 200), `markRead(id)`, `markAllRead()` y `delete(id)`. `markRead`/`markAllRead` escriben `is_read` y `read_at` desde el cliente.
- `lib/features/notifications/application/notifications_controller.dart`: providers `notificationsProvider` y `notificationsActionsProvider` para listar, marcar leída/todas y borrar.
- `lib/features/notifications/presentation/notifications_screen.dart`: pantalla informativa «Notificaciones en camino»; no consume los providers ni permite operar la bandeja.
- `lib/core/router/app_router.dart`: existe la ruta `/notifications`; `lib/shared/widgets/app_shell.dart` incluye el acceso «Notificaciones» en la navegación. No hay pantallas de preferencias, dispositivos, recordatorios, resumen diario ni permisos push.
- `pubspec.yaml`: no contiene `firebase_messaging`, `firebase_core`, `flutter_local_notifications` ni otro SDK de push/notificaciones locales. No hay `google-services.json`, `GoogleService-Info.plist`, `firebase_options.dart`, Service Worker de mensajería ni claves VAPID en el repositorio.

### 5.3 Firebase, Supabase y programación existente

- `firebase.json`: solo configura Firebase Hosting para `build/web`; `.firebaserc` define un proyecto por defecto para Hosting. No hay configuración verificada de apps Firebase Android/iOS/Web, FCM, APNs ni Web Push.
- `supabase/config.toml`: proyecto Supabase local; no hay configuración de notificaciones push. El estado remoto no se comprobó.
- `supabase/functions/`: única Edge Function `storage-cleanup`.
- La migración `20261130000200_storage_cleanup_schedule.sql` ya usa un patrón de servidor con `pg_cron` + `pg_net` y secretos en Vault (`storage_cleanup_url`, `storage_cleanup_token`) para invocar el worker de limpieza cada 5 minutos; si `pg_cron` no está disponible, la migración avisa y el worker debe invocarse manualmente. Es un antecedente local de patrón, **no prueba** de que las extensiones estén habilitadas ni configuradas en un entorno remoto.
- `profiles` tiene `timezone text not null default 'America/Costa_Rica'` y `locale`; los grants permiten al usuario actualizar `timezone`/`locale` propios. La calidad/población de esos valores y el tratamiento de cambios de zona quedan a validar.

### 5.4 Relación con Tiempo

- El módulo Tiempo está suspendido como funcionalidad principal según `docs/modelo-colaboracion-y-permisos.md` §12; su pantalla actual está en modo mantenimiento y no se modificó.
- `time_entries` y sus políticas/grants permanecen intactos y no deben tocarse ni eliminarse. Notificaciones no depende del temporizador ni construye alarmas.
- Los recordatorios de tareas se basan en fechas/estado de tareas y ocurrencias, no en registros de tiempo.

---

## 6. Arquitectura técnica candidata

**[Recomendación técnica]** La pila siguiente es la candidata acordada para evaluar. No está implementada y no fija versiones de paquetes: cualquier versión deberá comprobarse contra la versión de Flutter/Dart y plataformas del proyecto antes de adoptarla.

### 6.1 Componentes a evaluar

| Capa | Herramienta candidata | Responsabilidad candidata | Límite o condición |
| --- | --- | --- | --- |
| Flutter | `firebase_messaging` | Obtener/renovar token FCM, recibir mensajes y notificar cambios de token. | Requiere inicialización Firebase y configuración por plataforma; no envía por sí sola notificaciones programadas. |
| Flutter | `flutter_local_notifications` | Complemento de presentación y programación local **donde la plataforma lo admita**. | No sustituye la programación del servidor; no debe duplicar el mismo recordatorio que envíe push. |
| Flutter | Integración con bandeja interna DíaUno | Listar, filtrar, marcar leída, abrir destino seguro y configurar preferencias. | No puede ser el único origen de avisos; el servidor es la fuente de verdad. |
| Firebase | Firebase Cloud Messaging (FCM) | Transporte push hacia Android, iOS (vía APNs) y Web (Web Push/VAPID). | Entrega best-effort; requiere credenciales del servidor y configuración de cada app/entorno. |
| Firebase | Configuración Android, APNs iOS, Web Push/VAPID | Registro de apps, claves, permisos y Service Worker/PWA. | No existe en el repositorio; el estado remoto no se comprobó; nunca incluir credenciales administrativas en Flutter. |
| Supabase | PostgreSQL | Fuente de verdad de avisos, preferencias, recordatorios, dispositivos y entregas. | RLS y mínimo privilegio; sin DML directo innecesario del cliente. |
| Supabase | Supabase Cron (`pg_cron`/Cron) | Disparar periódicamente la revisión de recordatorios/entregas y resumen diario. | Disponibilidad y límites por entorno/plan a verificar; no asumir costos ni cuotas. |
| Supabase | Edge Functions | Procesar destinatarios, preparar entregas, invocar FCM y actuar como worker autenticado. | Secretos solo en servidor; validar invocación y evitar abuso; no confiar en datos del cliente. |
| Supabase | Vault | Guardar credenciales/secretos del servidor (por ejemplo service role, claves FCM/APNs). | Secretos por entorno, nunca en Git, migraciones, Flutter ni logs. |
| Servidor/base | Entidades candidatas de preferencias, dispositivos, entregas y recordatorios | Persistir estado y control de idempotencia/reintentos. | Solo si el modelo actual no cubre la necesidad; no duplicar `notifications` sin justificación. |

La lista exacta de paquetes y versiones, así como si `flutter_local_notifications` se usa en todas o algunas plataformas, queda **[Pendiente]** de compatibilidad y prueba.

### 6.2 Flutter

- `firebase_messaging` recibe mensajes FCM y comunica tokens al backend mediante una operación autenticada; no envía notificaciones por sí mismo ni contiene credenciales administrativas.
- `flutter_local_notifications` puede presentar notificaciones locales y, donde el sistema operativo lo permita, programar avisos locales. Se evaluará como complemento y no como sustituto del programador del servidor.
- Debe evitarse el doble aviso: si el servidor envía un recordatorio por push, la programación local del mismo recordatorio debe coordinarse o no duplicarse. La fuente de verdad es el servidor.
- La bandeja interna se integra con la ruta `/notifications` existente y con rutas internas seguras; los mensajes recibidos no deben navegar a URLs arbitrarias ni mostrar tokens.

### 6.3 Firebase y plataformas

- **Android:** configuración de la app Firebase, permiso de notificaciones en versiones de Android que lo exijan, recepción FCM en primer plano/segundo plano/cerrada y manejo de canales si se aprueba. No se asume que la recepción funcione sin configuración de sistema.
- **iOS:** integración APNs con credenciales de servidor, capacidades/entitlements y permisos del usuario; el estado remoto no está configurado ni verificado en esta auditoría.
- **Web/PWA:** Web Push con VAPID, Service Worker y compatibilidad del navegador/PWA. Los navegadores no permiten programar notificaciones futuras o repetitivas mediante el mecanismo local habitual; los recordatorios programados y el resumen diario en Web/PWA deben sostenerse en el servidor. El Service Worker puede presentar push recibido con la página cerrada solo dentro de las capacidades reales del navegador y con HTTPS.
- No se fijan versiones de SDK/paquetes ni se instalan dependencias en esta tarea.

### 6.4 Supabase, programación y `pg_net`

- PostgreSQL es la fuente de verdad. La bandeja interna se conserva aunque el usuario desactive push o el dispositivo no reciba el envío.
- **Supabase Cron** o el mecanismo programado equivalente debe revisar recordatorios vencidos y entregas pendientes con frecuencia definida y bajo bloqueo/idempotencia; el detalle de la frecuencia queda pendiente y no se inventan cuotas.
- **Edge Functions** procesan destinatarios y envíos: seleccionan entregas pendientes, validan autorización/preferencias vigentes, envían a FCM y registran resultado. Los secretos se guardan en **Vault** por entorno.
- **`pg_net` es una dependencia que requiere evaluación**: la documentación actual de Supabase lo señala como beta. La migración local de limpieza de Storage ya lo usa junto con `pg_cron`, pero para Notificaciones debe compararse antes de adoptarlo definitivamente:
  - Invocación programada mediante `pg_net` desde la base hacia la Edge Function.
  - Invocación programada mediante Supabase Cron hacia la Edge Function si el mecanismo disponible lo permite sin acoplar la lógica a una extensión beta.
  - Otro programador/servicio confiable que consulte pendientes y llame al worker, siempre con autenticación de servidor y secretos fuera del cliente.
- La decisión debe basarse en pruebas de disponibilidad, manejo de fallos, observabilidad y compatibilidad del entorno; no se asume que `pg_net` esté habilitado ni que su API sea estable. Si el programador no está disponible, debe haber aviso operativo y posibilidad de ejecución manual controlada, similar al patrón existente de limpieza de Storage.
- No se asumen costos ni cuotas de Firebase, Supabase, APNs, hosting ni servicios de terceros; deben documentarse con los planes reales antes de habilitar producción.

### 6.5 Flujo extremo a extremo candidato

**A. Evento de negocio (tarea, proyecto, finanzas/suscripción, colaboración):**

1. La operación de dominio se ejecuta en servidor; si corresponde, en la misma transacción registra el aviso en la bandeja interna y una o más entregas en estado pendiente con clave de idempotencia. La auditoría y la operación principal no se separan de forma insegura.
2. El servidor determina destinatarios reales y aplica autorización vigente; nunca acepta del cliente una lista arbitraria de destinatarios.
3. Un worker procesa entregas pendientes, comprueba de nuevo autorización, preferencia de canal, token activo y horario silencioso según política; llama a FCM y registra `enviado`, `fallido` o `cancelado`.
4. La app actualiza la bandeja al abrirse o recibir push; si el push no llega o está desactivado, la bandeja interna sigue disponible.

**B. Recordatorio programado o resumen diario:**

1. La configuración personal guarda reglas (offset/fecha-hora, zona horaria, resumen diario, horarios silenciosos).
2. El programador del servidor despierta periódicamente y reclama recordatorios/entregas vencidos con bloqueo; calcula el instante en UTC a partir de la zona del usuario.
3. En una transacción crea el aviso de bandeja y las entregas pendientes con clave de idempotencia única; no duplica si otro ejecutor corre a la vez o si se reintenta.
4. El worker envía push si está autorizado y activo; si el usuario completó/canceló/eliminó la tarea o el recurso cambió de estado, la revisión cancela el recordatorio antes de emitir.
5. Errores transitorios se reintentan con espera creciente y límite; errores permanentes o tokens revocados/inválidos se registran y desactivan el dispositivo.

---

## 7. Modelo de datos conceptual

No se cierra el esquema definitivo ni se escribe SQL. No crear una tabla nueva de bandeja si `public.notifications` puede evolucionar; cualquier evolución debe justificarse y preservar los datos existentes.

| Entidad candidata | Propósito | Estado actual verificado |
| --- | --- | --- |
| `notifications` (existente, posible evolución) | Bandeja interna: destinatario, categoría, título, cuerpo, destino seguro, leído/fecha, referencia al origen. Evaluar añadir clave de deduplicación/evento y categoría o mapeo para nuevas fuentes sin romper datos existentes. | Existe con columnas y RLS descritas en §5.1; sin clave de idempotencia ni estados de entrega. |
| `notification_preferences` | Preferencias personales: categorías activas, canal push, nivel de detalle, horario silencioso, resumen diario y horario, ajustes por proyecto. | No existe. |
| `notification_devices` | Dispositivos del usuario: plataforma, identificador/token push, estado activo/revocado, última renovación/uso y entorno. Un usuario puede tener varios. | No existe. |
| `notification_deliveries` | Control de envío por aviso/dispositivo/canal: estado, intentos, próximo reintento, error, fechas, clave de idempotencia. | No existe. |
| `task_reminders` | Reglas de recordatorio personal de tareas/ocurrencias: momento, opción predefinida o fecha/hora personalizada, estado, fecha calculada y relación con tarea. | No existe. |

### 7.1 Reglas de integridad y ciclo de vida

- **Idempotencia:** cada aviso/entrega debe llevar una clave de idempotencia determinista por evento de origen, destinatario, canal y ocurrencia de recordatorio/periodo. Restricciones únicas y bloqueos evitan duplicados ante reintentos, ejecuciones simultáneas del programador o cambios de fecha.
- **Estados de entrega:** al menos `pending`, `sent`, `failed` y `cancelled`, con transiciones válidas, número de intentos y motivo/error sanitizado. Los reintentos aplican a fallos transitorios con espera creciente y límite; un fallo permanente no se repite indefinidamente.
- **Cancelación:** al completar, cancelar, eliminar la tarea/recurso o revocar el permiso, las entregas futuras pendientes se cancelan; las ya enviadas no se pueden “desenviar”, pero dejan de generarse nuevas. Los registros históricos de entrega no deben contener contenido sensible innecesario.
- **Tokens de dispositivo:** pueden renovarse (token rotado), revocarse al cerrar sesión/desinstalar/denegar permiso o invalidarse por el proveedor. Un token inválido o revocado deja de utilizarse; no se borra el historial de entregas de forma silenciosa. Un mismo usuario puede tener varios dispositivos; la política de entrega a todos o al activo queda pendiente.
- **Preferencias:** propiedad estricta del usuario; cambios atómicos y auditables cuando corresponda. No participan en ninguna decisión de autorización de datos.
- **Recordatorios:** deben recalcularse si cambia fecha/hora de tarea, zona horaria o regla; una tarea sin hora usa la hora configurada por el usuario. Debe evitarse que un recordatorio antiguo siga pendiente tras reprogramación.
- **Bandeja existente:** conservar `notifications` y sus datos. Evaluar si la bandeja actual necesita ampliar categorías más allá de `task/agenda/finance/project/system`, añadir referencia de evento/idempotencia o separar metadatos de entrega; no duplicar la tabla sin justificación.
- **Limpieza y retención:** la eliminación de proyecto/suscripción/transacción ya borra algunas notificaciones por categoría y `target_id`; el nuevo modelo debería preferir conservar la bandeja propia y sanitizar/desvincular el destino o aplicar una política de retención aprobada, sin dejar entregas pendientes apuntando a recursos inexistentes. Retención de avisos, entregas y recordatorios **[Pendiente]**.
- **Privacidad de campos:** nunca guardar credenciales administrativas en tablas de cliente; tokens de dispositivo son sensibles, no se exponen a otros usuarios ni se imprimen en logs. Las escrituras de entregas y tokens se hacen por servidor/RPC; la lectura del usuario se limita a lo propio y a columnas seguras.

---

## 8. Seguridad y privacidad

Reglas obligatorias para cualquier implementación futura:

1. **Nunca almacenar credenciales administrativas de Firebase en Flutter.** Las claves privadas/APNs, service role y secretos viven en Vault/servidor por entorno.
2. **Enviar notificaciones desde un entorno confiable.** Las Edge Functions/workers validan su invocación (JWT de servicio o mecanismo aprobado) y no confían en parámetros de cliente para destinatario, rol o contenido.
3. **Validar identidad y autorización del destinatario en el servidor** al crear y al entregar. Respetar por separado permisos de proyectos y suscripciones; una persona retirada o rol revocado no recibe avisos nuevos.
4. **No incluir tokens de invitación en mensajes push**, títulos, cuerpos, enlaces visibles, notificaciones locales, logs ni analítica. El enlace de invitación se obtiene tras abrir la app y autenticarse; el push solo indica que hay una invitación en la bandeja.
5. **Evitar exponer datos financieros sensibles en la pantalla bloqueada.** Por defecto el push debe ser mínimo y configurable en nivel de detalle; montos, nombres de terceros, comprobantes o estados financieros sensibles no deben aparecer en texto visible salvo decisión expresa de privacidad. El cuerpo completo, en su caso, se consulta en la bandeja autenticada.
6. **Preferencias de contenido y detalle:** el usuario puede configurar categorías y nivel de detalle, pero esas preferencias no alteran autorizaciones ni roles.
7. **Separación preproducción/producción:** proyectos Firebase, credenciales FCM/APNs/VAPID, tokens de dispositivo, colas, entregas y secretos de Vault deben estar completamente separados por entorno. No reutilizar tokens ni datos de un entorno en otro.
8. **Tokens de dispositivo:** registrar solo tras autenticación, asociar a usuario/dispositivo/entorno, rotar cuando cambie, revocar en cierre de sesión/eliminación de cuenta/denegación de permiso y desactivar al recibir error de token inválido. No registrar tokens completos en logs ni enviarlos a terceros no autorizados.
9. **Contenido y plantillas:** construir textos con datos autorizados y escapados; limitar tamaño; no incluir correos de terceros, secretos, URLs externas arbitrarias ni información de otros proyectos/suscripciones.
10. **Rutas seguras:** el tap del push o de la bandeja solo navega a rutas internas permitidas y valida el recurso al abrir; si el usuario perdió acceso, muestra estado seguro sin filtrar datos del recurso.
11. **Abuso y ruido:** limitar tasa de creación/reenvío/recordatorios y evitar tormentas de notificaciones; valores concretos **[Pendiente]**. Un usuario no puede inscribir tokens de otro ni consultar preferencias/entregas ajenas.
12. **Pruebas negativas de seguridad:** usuario B no lee/actualiza/borra notificaciones, dispositivos ni preferencias de A; RLS/privilegios bloquean DML directo no autorizado; una persona retirada no recibe entregas; tokens vencidos/revocados no se usan.

---

## 9. Experiencia de usuario

### 9.1 Bandeja centralizada

- Accesible desde el acceso «Notificaciones» existente y la campana/indicador que se decida; muestra avisos propios con carga, vacío y error reintentable.
- Filtros por categoría (todas, tareas, proyectos, finanzas/suscripciones, colaboración, sistema) y, si se aprueba, por leído/no leído.
- Marcar como leída una notificación y marcar todas como leídas; conservar compatibilidad con `is_read`/`read_at`.
- Cada aviso permite abrir el recurso relacionado mediante ruta interna segura; si el recurso fue eliminado o el permiso revocado, mostrar mensaje genérico sin filtrar información.
- Estados de permiso del dispositivo: no solicitado, concedido, denegado, denegado permanentemente, no disponible en la plataforma; explicar cómo habilitar en ajustes del sistema sin bloquear la bandeja.
- Manejo de errores de entrega: los fallos de push no borran ni duplican avisos de la bandeja; mostrar estado si el usuario consulta dispositivos/preferencias.

### 9.2 Preferencias y permisos

- Pantalla de preferencias de notificaciones: categorías, canal push on/off, nivel de detalle, horarios silenciosos, resumen diario y horario, ajustes por proyecto si se aprueban y gestión de dispositivos.
- **[Aprobado]** La solicitud de permisos push aparece cuando el usuario activa una función que los requiere, no inmediatamente al abrir DíaUno. Debe explicarse el beneficio antes de invocar el diálogo del sistema.
- **[Aprobado]** El usuario puede desactivar push sin perder la bandeja interna; el historial y los avisos propios seguirán consultables.
- Si el permiso está denegado, no insistir en cada apertura; mostrar acción discreta para reintentar o abrir ajustes del sistema cuando corresponda.

### 9.3 Recordatorios y resumen diario

- En tareas con fecha/hora: selector de recordatorios con las opciones aprobadas y fecha/hora personalizada; para tareas solo con fecha, selector de hora de aviso y hora por defecto pendiente de definición.
- Mostrar zona horaria aplicada y permitir cancelar/editar recordatorios; reflejar la cancelación al completar/cancelar/eliminar la tarea.
- Resumen diario opcional con selector de horario y estado claro cuando está desactivado.
- En Web/PWA explicar que push y programación dependen del permiso del navegador y que los recordatorios programados funcionan con respaldo del servidor, sin prometer comportamiento local no soportado.

### 9.4 Accesibilidad y responsive

- Móvil (320/390 px), tableta y escritorio sin desbordes; temas claro/oscuro con tokens existentes; foco visible por teclado, semántica de botones/estados y mensajes de error en español que no expongan tokens, correos ni detalles internos.

---

## 10. Plan de implementación propuesto (10 fases)

Cada fase es verificable y no habilita interfaces antes de validar su backend, RLS y pruebas. Los nombres de archivos/paquetes son candidatos futuros: no se crean ni instalan en esta tarea.

### Fase 1 — Auditoría de `notifications`, RLS y flujo actual

- **Objetivo:** confirmar en el entorno objetivo el esquema/RLS/privilegios de `notifications`, ausencia de escritores, consumidores Flutter reales y limpieza existente; fijar el contrato de categorías/eventos y las decisiones operativas mínimas.
- **Dependencias:** ninguna; esta auditoría local ya dejó hechos verificados (§5), pero falta validar entorno remoto y completar decisiones de retención/categorías.
- **Entregables candidatos:** informe de auditoría por entorno y pruebas SQL base de RLS/privilegios de `notifications`; inventario de eventos y destinatarios; decisión documentada de evolución de la tabla existente.
- **Riesgos:** asumir que los `notifications` existentes se entregan (no hay generador); romper filas/consultas actuales; duplicar tabla sin justificación. Mitigación: línea base de pruebas, migración evolutiva compatible y matriz de eventos.
- **Criterios de aceptación:** esquema/RLS/privilegios confirmados; catálogo inicial de eventos y autorización aprobado; bandeja actual conservada; sin escrituras directas no autorizadas.

### Fase 2 — Modelo de preferencias y bandeja interna

- **Objetivo:** disponer de preferencias personales y bandeja interna operativa (carga, filtros, leída/no leída, borrar) sobre `notifications` o su evolución justificada, con RLS y RPC/controles de servidor.
- **Dependencias:** Fase 1; definición de categorías visibles y política de retención/borrado.
- **Entregables candidatos:** entidad `notification_preferences` (o equivalente), RPC de consulta/actualización de preferencias y marcado de leídas; pruebas SQL de aislamiento; integración de `/notifications` con estados y filtros.
- **Riesgos:** confundir preferencias con permisos; que el cliente escriba campos no permitidos; degradar UX por 200 avisos máximo actual. Mitigación: RLS por `user_id`, separación conceptual, paginación/consulta acotada y pruebas.
- **Criterios de aceptación:** cada usuario solo ve/actualiza sus preferencias y avisos; marcar leída/todas y borrar funcionan; desactivar push no elimina bandeja; ningún cambio de preferencia altera autorización.

### Fase 3 — Recordatorios individuales de tareas

- **Objetivo:** modelar y permitir configurar recordatorios personales de tareas (a la hora, 15/30 min, 1 h, 1 día antes y fecha/hora personalizada; hora configurable para tareas sin hora), con reprogramación y cancelación seguras.
- **Dependencias:** Fase 2; modelo de tareas/ocurrencias y estados; definición de valor por defecto de hora y reglas de recurrencia; la ejecución programada real depende de la Fase 6.
- **Entregables candidatos:** `task_reminders`/equivalente, RPC de crear/editar/cancelar recordatorios, disparadores/controles de recálculo ante cambios de tarea u ocurrencia; UI de configuración en tarea.
- **Riesgos:** recordatorios duplicados o residuales al cambiar fecha; tareas sin hora ambiguas; ocurrencias recurrentes mal asociadas; zona horaria incorrecta. Mitigación: clave de idempotencia, recálculo atómico, cancelación en completar/cancelar/eliminar y pruebas de cambio de fecha/zona.
- **Criterios de aceptación:** opciones aprobadas disponibles; cambio de fecha actualiza pendientes sin duplicar; completar/cancelar/eliminar cancela futuros; sin envíos para estado no vigente.

### Fase 4 — Registro y administración de dispositivos push

- **Objetivo:** registrar, renovar, listar y revocar dispositivos/tokens push por usuario y entorno, con múltiples dispositivos y estados de permiso.
- **Dependencias:** Fase 1–2; definición de política de múltiples dispositivos y cierre de sesión; configuración de entorno (aunque el envío real sea Fase 5).
- **Entregables candidatos:** `notification_devices`, RPC autenticadas de registro/renovación/revocación, pantalla de dispositivos/estado de permisos, pruebas SQL de aislamiento/token ajeno.
- **Riesgos:** token asociado a otra cuenta, tokens obsoletos consumiendo envíos, fuga de tokens en logs, mezcla entre entornos. Mitigación: asociación por `auth.uid()`, unicidad por entorno/token, revocación y redacción.
- **Criterios de aceptación:** usuario gestiona solo sus dispositivos; tokens renovados reemplazan al anterior; revocados/inválidos no se usan; separación por entorno verificada.

### Fase 5 — Integración de Firebase Cloud Messaging en Android, iOS y Web

- **Objetivo:** inicializar Firebase/FCM por plataforma, recibir mensajes y obtener/renovar tokens, con configuración de permisos y presentación en primer plano/segundo plano/cerrada donde la plataforma lo permita.
- **Dependencias:** Fase 4; configuración de proyectos Firebase y credenciales APNs/VAPID por entorno (no realizada aquí); verificación de compatibilidad de versiones de paquetes con Flutter del proyecto.
- **Entregables candidatos:** integración `firebase_messaging`/inicialización, configuración Android/iOS/Web y Service Worker, manejo de permiso contextual y presentación local complementaria si se aprueba.
- **Riesgos:** incompatibilidad de versiones; credenciales mal configuradas o filtradas; comportamiento distinto en Web/PWA; doble presentación local+push; bloqueo de app si se pide permiso al inicio. Mitigación: matrices de pruebas por plataforma, permisos contextuales, coordinación servidor/local y secretos fuera del cliente.
- **Criterios de aceptación:** token obtenido/renovado en plataformas soportadas; recepción en los estados probados; permiso solicitado solo al activar push; Web/PWA con Service Worker/VAPID documentado; sin secretos en cliente.

### Fase 6 — Programador de servidor y Edge Functions

- **Objetivo:** implementar la evaluación periódica de recordatorios y el worker de entregas con idempotencia, estados, reintentos, cancelación y secretos en Vault.
- **Dependencias:** Fases 2–5; decisión sobre mecanismo de programación (`pg_net` beta frente a alternativas, Supabase Cron/worker externo) y pruebas de disponibilidad del entorno; definición inicial de reintentos/frecuencia.
- **Entregables candidatos:** entidades `notification_deliveries`/outbox, RPC/trigger de encolado, Edge Function de envío FCM, programador/discronizador con bloqueo, Vault por entorno, observabilidad y ejecución manual controlada.
- **Riesgos:** ejecuciones simultáneas duplicando envíos; fallos parciales entre bandeja y envío; `pg_net` beta o cron no disponible; reintentos infinitos; costos/cuotas no verificados. Mitigación: claves de idempotencia, reclamación con bloqueo, estados/reintentos acotados, aviso operativo, evaluación comparativa de programador y documentación de cuotas reales antes de escalar.
- **Criterios de aceptación:** una sola entrega por aviso/dispositivo aunque corran dos workers; fallos transitorios se reintentan y permanentes se registran; tokens inválidos se desactivan; desactivar push no crea envío pero sí conserva bandeja; cancelación detiene pendientes.

### Fase 7 — Notificaciones de proyectos, suscripciones y aportes

- **Objetivo:** emitir avisos autorizados de proyectos (fechas/eventos/cambios/actividad relevante) y finanzas/suscripciones (vencimientos, pagos al proveedor, aportes pendientes/confirmados, cambios de reparto, obligaciones), respetando permisos independientes.
- **Dependencias:** Fase 6; modelo de permisos independientes de suscripciones (`docs/modelo-colaboracion-y-permisos.md` fases 3–5); eventos/estados de periodos, pagos y aportes definidos.
- **Entregables candidatos:** emisores/RPC de eventos de dominio que encolan avisos y entregas; plantillas mínimas sin datos sensibles; filtros por rol/proyecto/suscripción; pruebas de aislamiento y preferencias.
- **Riesgos:** difundir avisos financieros a miembros del proyecto sin autorización de suscripción; enviar montos en pantalla bloqueada; avisos obsoletos tras cambio de estado/reparto. Mitigación: cálculo de destinatarios en servidor, doble validación al entregar, contenido genérico por defecto y eventos con estado/versionado.
- **Criterios de aceptación:** eventos de §3.2–3.3 generan avisos solo a destinatarios autorizados; ni proyecto→suscripción ni suscripción→proyecto conceden avisos; contenido y nivel de detalle respetan privacidad; sin duplicados.

### Fase 8 — Invitaciones y cambios de membresía

- **Objetivo:** notificar invitaciones, aceptación/revocación, cambios de rol/membresía y transferencias de propiedad de proyectos y suscripciones, sin guardar tokens de invitación en el mensaje.
- **Dependencias:** Fases 2, 6; modelos/RPC de invitaciones y membresías de los documentos de proyectos y suscripciones (fases generales 1–4 y 7); decisión sobre avisos obligatorios en bandeja.
- **Entregables candidatos:** eventos de dominio transaccionales que crean aviso/entrega; enlaces internos seguros a invitaciones; pruebas de no filtración de tokens/correos y de revocación.
- **Riesgos:** incluir token o correo en push/logs; invitar/notificar a persona equivocada; miembro retirado recibe avisos; confundir notificación con aceptación de invitación. Mitigación: plantilla sin secretos, referencia solo a `/notifications`/ruta interna autenticada, autorización por destinatario y separación estricta del flujo de aceptación.
- **Criterios de aceptación:** invitaciones y cambios generan bandeja/push sin token; el aviso no crea ni acepta membresía; aceptar/revocar se refleja según el flujo de dominio; retirados dejan de recibir; preferencias no bloquean autorización.

### Fase 9 — Resumen diario y horarios silenciosos

- **Objetivo:** aplicar preferencias de horarios silenciosos y resumen diario opcional con horario configurable por zona horaria, agrupando o retrasando según la política aprobada.
- **Dependencias:** Fases 2 y 6; definiciones pendientes de contenido del resumen, comportamiento en silencio y zona horaria/DST; datos de avisos ya operativos (fases 7–8 para contenido).
- **Entregables candidatos:** lógica de ventana silenciosa y resumen en servidor, programación por usuario/zona, plantilla de resumen, estado vacío y pruebas de cambio de zona/DST.
- **Riesgos:** errores en cambios de horario/DST; silenciar avisos críticos; resúmenes duplicados o vacíos; spam diario. Mitigación: cálculo en servidor con zona IANA del perfil, pruebas de DST, política explícita por tipo de aviso y clave de idempotencia por usuario/día.
- **Criterios de aceptación:** ningún envío fuera de ventana cuando corresponda; resumen diario respeta horario/zona y preferencias; cambios de zona no duplican; bandeja conserva avisos aunque push esté silenciado.

### Fase 10 — Pruebas completas y activación controlada

- **Objetivo:** validar integralmente backend, RLS, idempotencia, entrega, privacidad y UX antes de habilitar la experiencia a usuarios.
- **Dependencias:** Fases 1–9 completas; configuración de entornos y pruebas reales Android/iOS/Web/PWA; criterios de privacidad aprobados; plan de observabilidad y soporte.
- **Entregables candidatos:** suites SQL de RLS/privilegios, pruebas de concurrencia/idempotencia, pruebas de widgets/navegación, pruebas de dispositivo/emulador/navegador, documentación de resultados y guía operativa.
- **Riesgos:** cobertura insuficiente en app cerrada/segundo plano, tokens reales, Web/PWA, cambios de zona, o costos/cuotas desconocidos. Mitigación: matriz de pruebas explícita, entorno de pruebas separado, presupuesto/cuotas documentados antes de producción.
- **Criterios de aceptación:** todos los casos de §11 en verde; ningún aviso a persona no autorizada; sin duplicados bajo concurrencia/reintentos; sin tokens/credenciales en logs ni payload; interfaces activadas solo tras backend validado; operación y reversión documentadas.

---

## 11. Pruebas necesarias

Plan mínimo de cobertura futura (ninguna prueba se implementa en esta tarea):

| Área | Casos obligatorios |
| --- | --- |
| Horarios y zonas horarias | Cálculo en UTC desde zona IANA del perfil; cambios de zona; cambios de horario de verano/DST; tareas sin hora; resumen diario en zona local. |
| Cambios de fecha de tarea | Reprogramación actualiza recordatorios pendientes; no quedan avisos de la fecha anterior; sin duplicar envíos; ocurrencias recurrentes según regla aprobada. |
| Tareas completadas, canceladas o eliminadas | Cancelación de recordatorios/entregas futuras; el paso del programador no emite el aviso; la bandeja histórica conserva lo ya emitido según retención. |
| Recordatorios repetidos | Varios recordatorios válidos para una tarea; no repetición tras reinicio del programador; idempotencia por recordatorio/ocurrencia. |
| Ejecuciones simultáneas del programador | Dos o más instancias reclaman los mismos pendientes; solo una emite; sin duplicados de bandeja ni entregas. |
| Duplicados e idempotencia | Reintento del mismo evento, doble clic de creación, reprogramación y reintento de worker; clave única y estado consistente. |
| Reintentos de entrega | Fallo transitorio reintenta con espera/límite; fallo permanente no se repite; agotamiento de intentos deja estado visible; no se pierde el aviso de bandeja. |
| Tokens vencidos o revocados | Token inválido/desregistrado deja de usarse y se desactiva; renovación reemplaza token anterior; token revocado en logout no recibe; token de otro usuario no se acepta. |
| Varios dispositivos por usuario | Entrega según política aprobada; revocar uno no afecta a los demás; duplicados entre dispositivos controlados. |
| Preferencias personales y horarios silenciosos | Desactivar push conserva bandeja; filtros por categoría/proyecto; silencio retrasa/agrupa/suprime según política; usuario B no lee ni cambia preferencias de A. |
| App abierta, segundo plano y cerrada | Android, iOS y Web/PWA en cada estado; recepción/presentación; apertura de ruta interna segura; comportamiento si el recurso ya no existe o no hay permiso. |
| Android, iOS y Web/PWA | Configuración de permisos, canales/entitlements/VAPID/Service Worker; limitación Web para programación local futura; respaldo del servidor. |
| Permisos de proyectos y suscripciones | Separación mutua; miembro de proyecto sin suscripción no recibe avisos financieros; participante sin proyecto no recibe avisos internos; cambio/revocación de rol corta avisos; transferencia de propiedad actualiza destinatarios. |
| Invitaciones sin información sensible | Push/bandeja no contienen token, correo de terceros ni enlace externo arbitrario; la aceptación solo ocurre en el flujo autenticado; invitación revocada/vencida no se notifica como vigente. |
| Seguridad de datos y dispositivos | RLS/privilegios de `notifications`, preferencias, dispositivos y entregas; DML directo no autorizado; tokens fuera de logs; sin credenciales admin en Flutter; aislamiento preproducción/producción. |
| Resumen diario y limpieza | Resumen respeta horario/zona/preferencias; no duplica por reintentos; limpieza al eliminar proyecto/suscripción/tarea no deja entregas pendientes ni borra bandeja de otros usuarios. |

---

## 12. Riesgos técnicos y de privacidad

Hechos verificados en el repositorio local; **ninguno está corregido por esta documentación**.

| ID | Riesgo verificado o de diseño | Impacto | Mitigación recomendada | Fase |
| --- | --- | --- | --- | --- |
| NR1 | `notifications` existe con RLS, pero no hay trigger/función/Edge Function que la alimente y la pantalla es informativa. | Alto: hoy no hay avisos reales generados por el sistema; implementar UI antes daría falsa funcionalidad. | Definir emisores de eventos/outbox en servidor, activar bandeja tras Fase 2 y no prometer notificaciones en UI hasta validar backend. | 1, 2, 6 |
| NR2 | No existen preferencias, dispositivos, entregas ni recordatorios; no hay clave de idempotencia en `notifications`. | Alto: duplicados o pérdida de avisos; imposibilidad de controlar reintentos, revocaciones y silencios. | Modelo conceptual de §7, claves únicas idempotentes, estados/reintentos acotados y evolución no destructiva de `notifications`. | 2–6 |
| NR3 | Programación local y push podrían duplicar el mismo recordatorio si ambos se usan sin coordinación. | Medio/alto: doble aviso al usuario y desconfianza. | Servidor como fuente de verdad; usar programación local solo como presentación/alternativa coordinada o no duplicada; idempotencia por recordatorio. | 3–6 |
| NR4 | `task_occurrences` tiene `due_date` y estado; la hora está en `tasks.due_time` nullable. Cambios de fecha, recurrencia, DST o zona pueden calcular mal el aviso. | Medio/alto: recordatorios a destiempo o perdidos. | Cálculo en servidor con zona del usuario, recálculo al cambiar tarea/zona, pruebas de DST y opciones de tarea sin hora. | 3, 6, 9 |
| NR5 | No hay SDK/config Firebase en el proyecto; solo Hosting. Faltan Android/iOS/Web, APNs/VAPID, Service Worker y credenciales. | Alto: push no funcional; riesgo de configurar secretos en lugar equivocado. | Fase 5 con configuración por entorno, herramientas compatibles verificadas y secretos solo en servidor/Vault. | 4, 5, 8 |
| NR6 | Web/PWA no admite programación local fiable de avisos futuros/repetitivos; requiere servidor. | Alto: recordatorios y resumen diario no funcionarían en navegador si se intentan solo en cliente. | Programador/worker en servidor para avisos programados; Service Worker/VAPID solo para push permitido; documentar límites en UI. | 6, 9 |
| NR7 | `pg_net` está señalado como beta según su documentación actual; la migración local de limpieza ya lo usa con `pg_cron` y Vault, pero no se verificó el entorno remoto. | Medio/alto: programador no disponible o dependiente de API cambiante; fallos silenciosos. | Evaluar comparativamente Supabase Cron/worker/invocación y `pg_net`; pruebas de disponibilidad, aviso operativo y ejecución manual controlada. | 6 |
| NR8 | `flutter_local_notifications` depende de permisos/canales del sistema y no está en `pubspec.yaml`; versiones no verificadas contra Flutter del proyecto. | Medio: incompatibilidad de compilación o comportamiento desigual. | Comprobar compatibilidad antes de fijar versión; mantenerlo como complemento opcional; pruebas Android/iOS/Web. | 5 |
| NR9 | Los tokens push y credenciales administrativas son sensibles; no hay almacenamiento/gestión implementada. | Alto: acceso no autorizado, envíos a dispositivo ajeno o filtración entre entornos. | Credenciales solo en servidor/Vault por entorno; tokens asociados a usuario autenticado, renovables/revocables, nunca en logs ni Flutter admin. | 4, 5, 6 |
| NR10 | Privacidad en pantalla bloqueada: avisos financieros o de terceros podrían quedar visibles sin autenticación. | Alto/medio: fuga de información sensible. | Payload mínimo por defecto, nivel de detalle configurable, contenido completo solo en bandeja autenticada; evitar montos/nombres/correos/tokens en lockscreen. | 6–9 |
| NR11 | Los triggers de limpieza actuales borran `notifications` por categoría/target (`finance`/`project`) sin FK; avisos de tareas/agenda no tienen limpieza equivalente; futuras entregas podrían quedar huérfanas. | Medio: avisos obsoletos o pérdida inesperada de historial de bandeja al borrar recursos. | Política de retención/cancelación explícita; cancelar entregas pendientes y desvincular/sanitizar destino sin afectar a otros usuarios. | 2, 6–9 |
| NR12 | Preferencias personales podrían confundirse con autorización o usarse para saltar permisos. | Alto: acceso a avisos de proyectos/suscripciones ajenos. | Separar preferencias de roles; autorización en servidor al crear y entregar; pruebas negativas de independencia proyecto/suscripción. | 2, 7, 8 |
| NR13 | Sin proveedor de correo; no hay canal email implementado. | Medio: expectativa de envío por correo no cumplida. | No prometer correo; mantener bandeja/push y evaluar proveedor solo con aprobación posterior. | 8, 11 |
| NR14 | Costos, cuotas, límites de FCM/Supabase/APNs y capacidad del programador no están documentados ni verificados. | Medio: bloqueo operativo o gastos no previstos al escalar. | Documentar planes/cuotas reales antes de habilitar producción; no asumir cifras; presupuesto y alertas operativas. | 6, 10 |

---

## 13. Decisiones aprobadas, recomendaciones y pendientes

### 13.1 Aprobadas por producto

- Notificaciones es un sistema transversal planificado que avisa sobre eventos que requieren atención, incluso con la aplicación cerrada.
- Distinción funcional entre bandeja interna, push, recordatorios programados, resumen diario y preferencias personales.
- La bandeja interna conserva avisos aunque el usuario desactive push; los permisos push se solicitan cuando activa una función que los requiere, no al abrir la aplicación.
- Cuatro categorías de fuentes: tareas, proyectos, finanzas/suscripciones y colaboración (§3).
- No enviar todos los eventos a todos los miembros automáticamente; respetar la autorización independiente de proyectos y suscripciones.
- Recordatorios de tareas con opciones: a la hora establecida, 15/30 minutos antes, 1 hora antes, 1 día antes y fecha/hora personalizada; hora configurable cuando la tarea solo tiene fecha; resumen diario opcional con horario configurable.
- Respeto de zona horaria, horarios silenciosos, preferencias por categoría/proyecto, estado de la tarea y del recurso; cancelar/reprogramar al completar, cancelar, eliminar o cambiar fecha sin duplicar.
- Las preferencias de notificación no son roles ni permisos de autorización.
- Seguridad: sin credenciales administrativas Firebase en Flutter; envío desde servidor; validación de destinatario; sin tokens de invitación en push; evitar datos financieros sensibles en pantalla bloqueada; contenido/detalle configurable; separación preproducción/producción.
- Tiempo queda suspendido como módulo principal de la primera versión; sus datos y esquema no se eliminan; Notificaciones no depende de un temporizador (`docs/modelo-colaboracion-y-permisos.md` §12).

### 13.2 Recomendaciones técnicas

- Stack candidato a evaluar: Flutter (`firebase_messaging`, complemento `flutter_local_notifications` donde aplique), Firebase Cloud Messaging/APNs/Web Push VAPID/Service Worker, Supabase PostgreSQL/Cron/Edge Functions/Vault y entidades candidatas de §7.
- El servidor es fuente de verdad y autoridad de programación; la programación local no sustituye al servidor ni debe duplicar envíos.
- Idempotencia obligatoria, estados de entrega explícitos, reintentos acotados, cancelación por estado del recurso y revocación/renovación de tokens.
- Evaluar `pg_net` (beta documentada) frente a alternativas antes de fijarlo como dependencia definitiva; verificar disponibilidad por entorno.
- No fijar versiones de paquetes sin comprobar compatibilidad con Flutter/Dart del proyecto.
- Documentar costos/cuotas reales antes de habilitar servicios; no asumir valores.
- Integrar la UI de bandeja/preferencias solo tras validar backend, RLS y pruebas; las pantallas actuales permanecen como estén (Notificaciones informativa; Tiempo en mantenimiento).

### 13.3 Pendientes de definición

- Valor por defecto de hora de aviso para tareas con fecha sin hora; límites y relación de fecha/hora personalizada con el vencimiento; máximo de recordatorios por tarea y tratamiento de tareas recurrentes/ocurrencias futuras.
- Comportamiento exacto durante horarios silenciosos (retrasar, agrupar o suprimir según criticidad), días de semana, y qué avisos son obligatorios en bandeja frente a los que el usuario puede desactivar.
- Contenido, alcance y hora del resumen diario; qué incluye (no leídos, próximos, ambos), qué ocurre en días vacíos y si crea aviso propio.
- Nivel de detalle por defecto y configuraciones permitidas de contenido en pantalla bloqueada; tratamiento de nombres de terceros, montos y comprobantes.
- Política de reintentos (número máximo, espera, clasificación de errores), frecuencia del programador, retención de avisos/entregas/recordatorios y comportamiento al cerrar sesión o eliminar cuenta/dispositivo.
- Multi-dispositivo: enviar a todos los dispositivos activos o solo al último/activo; sincronización de leído/borrado entre dispositivos; límites de dispositivos.
- Mecanismo definitivo de programación en servidor y decisión sobre `pg_net`, `pg_cron`/Supabase Cron u otra alternativa; plan de contingencia si no está disponible.
- Configuración real de Firebase/APNs/VAPID/Service Worker por entorno, proyecto(s) y credenciales; versiones compatibles de paquetes; costos y cuotas de servicios.
- Supresión de autoavisos (no notificar al actor de su propia acción), agrupación/colapso de avisos repetidos, localización/plantillas y política de textos.
- Canal de correo electrónico y proveedor (ausente en el repositorio); no forma parte de esta propuesta sin aprobación posterior.
- Integración exacta de recordatorios con ocurrencias recurrentes y con futuros módulos; Tiempo permanece suspendido y no es dependencia.

---

## 14. Criterios globales de aceptación futura (no ejecutados)

1. La bandeja interna existe, es filtrable y conserva avisos aunque push esté desactivado; ninguna pantalla promete avisos antes de que el backend los genere.
2. Cada envío/entrega tiene clave de idempotencia, estado explícito y reintentos acotados; ejecuciones concurrentes y reintentos no duplican avisos.
3. Los recordatorios de tareas ofrecen las opciones aprobadas, respetan zona horaria/silencio/preferencias y se reprograman/cancelan correctamente al cambiar fecha, completar, cancelar o eliminar.
4. Push funciona según lo validado en Android, iOS y Web/PWA; en Web/PWA los avisos programados se sostienen en servidor; los permisos se piden de forma contextual.
5. Los tokens de dispositivo se registran/renuevan/revocan correctamente, nunca se exponen a otros usuarios ni se usan tras revocación; entornos separados.
6. Ningún aviso se crea ni entrega a destinatario no autorizado; se respeta la independencia proyecto/suscripción y preferencias no modifican autorización.
7. Ningún push, bandeja ni log contiene tokens de invitación, credenciales administrativas ni datos financieros sensibles en pantalla bloqueada por defecto.
8. Resumen diario y horarios silenciosos funcionan por zona horaria y preferencias sin duplicar ni silenciar avisos críticos fuera de política.
9. La programación del servidor es observable, tolera fallos y no depende sin evaluación de `pg_net` beta; existen aviso operativo y ejecución manual de respaldo.
10. Costos/cuotas reales están documentados antes de producción; no se fijan versiones de paquetes incompatibles ni valores inventados.
11. La matriz de pruebas de §11 está cubierta y los criterios de seguridad de §8 se verifican antes de activar la interfaz.

---

## 15. Referencias verificadas

- `docs/modelo-colaboracion-y-permisos.md` §8–§9 (riesgos y plan general), §12 (decisiones de producto, prioridades y Tiempo).
- `docs/propuesta-gestion-personas-proyectos.md` §5.3, §13.4 (invitaciones y notificaciones).
- `docs/propuesta-suscripciones-compartidas.md` §6.1–§6.3, §7–§9 (eventos financieros y autorización independiente).
- `supabase/migrations/20261118000000_initial_schema.sql`: tabla `notifications`, índice, RLS, `profiles` (`timezone`, `locale`), `tasks`/`task_occurrences` (`due_time`, `due_date`, `status`), `time_entries`.
- `supabase/migrations/20261123000100_delete_cleanup.sql`: limpieza de notificaciones en borrado de transacciones, suscripciones y proyectos.
- `supabase/migrations/20261129000000_authenticated_table_grants.sql` y `supabase/migrations/20261130000000_least_privilege_hardening.sql`: grants y revocación de `INSERT` en `notifications`.
- `supabase/tests/security_hardening_test.sql`: comprobación de privilegios de `notifications`.
- `supabase/migrations/20261130000100_storage_cleanup_jobs.sql`, `20261130000200_storage_cleanup_schedule.sql` y `supabase/functions/storage-cleanup/index.ts`: patrón existente de cola, `pg_cron`/`pg_net`, Vault y único worker Edge Function.
- `lib/features/notifications/data/notifications_repository.dart`, `lib/features/notifications/application/notifications_controller.dart`, `lib/features/notifications/presentation/notifications_screen.dart`.
- `lib/core/router/app_router.dart`, `lib/shared/widgets/app_shell.dart`, `pubspec.yaml`, `firebase.json`, `.firebaserc`, `supabase/config.toml`.
- `lib/features/time/presentation/time_screen.dart`, `lib/features/time/data/time_repository.dart`, `lib/features/time/application/time_controller.dart` (estado actual preservado; no modificado).
- `docs/preproduccion.md`: contexto histórico; estado remoto no verificado en esta tarea.
