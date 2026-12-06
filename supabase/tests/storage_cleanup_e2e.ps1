# Prueba end-to-end de la limpieza física de Storage contra el stack local.
#
# Requisitos:
#   * `supabase start` con el Edge Runtime en marcha.
#   * Docker Desktop.
#
# Uso:
#   pwsh -File supabase/tests/storage_cleanup_e2e.ps1
#
# El script:
#   1. Crea objetos sintéticos en task-evidence, finance-receipts y avatars.
#   2. Crea filas de `files` enlazadas a un proyecto/ocurrencia/transacción.
#   3. Borra las filas para que el trigger encole trabajos.
#   4. Invoca la Edge Function con la service_role key local.
#   5. Verifica que sólo se borraron las rutas exactas y que `avatars` sigue.
#   6. Limpia todos los datos sintéticos.
#
# No imprime claves: lee `supabase status -o env` y las mantiene en variables.

[CmdletBinding()]
param(
  [string]$DbContainer = ""
)

$ErrorActionPreference = "Stop"

function Fail([string]$Message) { throw "FALLO: $Message" }

function Assert([bool]$Condition, [string]$Message) {
  if (-not $Condition) { Fail $Message }
  Write-Host "OK  $Message"
}

# --- Claves locales (sin mostrarlas) -----------------------------------------
$previousEap = $ErrorActionPreference
$ErrorActionPreference = "Continue"
$statusText = supabase status -o env 2>&1 | Out-String
$ErrorActionPreference = $previousEap
$status = @{}
foreach ($line in ($statusText -split "`r?`n")) {
  if ($line -match '^([A-Z_]+)=(.*)$') { $status[$matches[1]] = $matches[2].Trim('"') }
}
$api = $status["API_URL"]
$functions = $status["FUNCTIONS_URL"]
$serviceKey = $status["SERVICE_ROLE_KEY"]
$anonKey = $status["ANON_KEY"]
if (-not $api -or -not $functions -or -not $serviceKey -or -not $anonKey) {
  Fail "no se pudieron leer API_URL/FUNCTIONS_URL/keys desde supabase status"
}

if (-not $DbContainer) {
  $DbContainer = (docker ps --filter "name=supabase_db_" --format "{{.Names}}" |
    Select-Object -First 1)
}
if (-not $DbContainer) { Fail "no se encontró el contenedor supabase_db_*" }

$serviceHeaders = @{ Authorization = "Bearer $serviceKey" }
$anonHeaders = @{ Authorization = "Bearer $anonKey" }
$workerUrl = "$functions/storage-cleanup"

function Invoke-Psql([string]$Sql) {
  $previousEap = $ErrorActionPreference
  $ErrorActionPreference = "Continue"
  $output = $Sql | docker exec -i $DbContainer psql -U postgres -d postgres -v ON_ERROR_STOP=1 -t -A 2>&1
  $code = $LASTEXITCODE
  $ErrorActionPreference = $previousEap
  if ($code -ne 0) {
    $output | Write-Host
    Fail "psql devolvió $code"
  }
  return $output
}

function Put-Object([string]$Bucket, [string]$Path) {
  $uri = "$api/storage/v1/object/$Bucket/$Path"
  Invoke-RestMethod -Method Post -Uri $uri -Headers @{
    Authorization = "Bearer $serviceKey"
    "x-upsert" = "true"
  } -ContentType "text/plain" -Body "synthetic-$([guid]::NewGuid())" | Out-Null
}

function Get-Names([string]$Bucket, [string]$Prefix) {
  $body = @{
    prefix = $Prefix
    limit = 200
    offset = 0
    sortBy = @{ column = "name"; order = "asc" }
  } | ConvertTo-Json -Depth 4
  $items = Invoke-RestMethod -Method Post -Uri "$api/storage/v1/object/list/$Bucket" `
    -Headers $serviceHeaders -ContentType "application/json" -Body $body
  return @($items | ForEach-Object { $_.name })
}

function Remove-Object([string]$Bucket, [string]$Path) {
  try {
    Invoke-RestMethod -Method Delete -Uri "$api/storage/v1/object/$Bucket/$Path" `
      -Headers $serviceHeaders | Out-Null
  } catch {
    # 404 es aceptable al limpiar.
  }
}

function Invoke-Worker([hashtable]$Headers) {
  Invoke-RestMethod -Method Post -Uri $workerUrl -Headers $Headers `
    -ContentType "application/json" -Body "{}"
}

# --- Preparación -------------------------------------------------------------
$owner = "c1111111-1111-4111-8111-111111111111"
$project = "c2222222-2222-4222-8222-222222222222"
$task = "c3333333-3333-4333-8333-333333333333"
$tx = "c9999999-9999-4999-8999-999999999999"

$createdObjects = @(
  @("task-evidence", "cleanup-test/tasks/target.txt"),
  @("task-evidence", "cleanup-test/tasks/missing.txt"),
  @("task-evidence", "cleanup-test/tasks/shared.txt"),
  @("task-evidence", "cleanup-test/dir/sibling.txt"),
  @("finance-receipts", "cleanup-test/receipts/receipt.txt"),
  @("avatars", "cleanup-test/avatars/avatar.png")
)

try {
  # 0. Autorización: sin token, con token anon y con token inválido.
  foreach ($case in @(
      @{ Name = "sin Authorization"; Headers = @{} },
      @{ Name = "con token anon"; Headers = $anonHeaders },
      @{ Name = "con token inválido"; Headers = @{ Authorization = "Bearer no-es-un-jwt" } }
    )) {
    $code = 0
    try {
      Invoke-Worker $case.Headers | Out-Null
    } catch {
      $code = [int]$_.Exception.Response.StatusCode
    }
    Assert ($code -eq 401) "worker rechaza $($case.Name) (HTTP $code)"
  }

  # 1. Objetos sintéticos.
  foreach ($obj in $createdObjects) { Put-Object $obj[0] $obj[1] }
  foreach ($obj in $createdObjects) {
    $folder = ($obj[1] -split '/')[0..(($obj[1] -split '/').Count - 2)] -join '/'
    $name = ($obj[1] -split '/')[-1]
    Assert ((Get-Names $obj[0] $folder) -contains $name) "objeto creado: $($obj[0])/$($obj[1])"
  }

  # 2. Fixtures. Las filas `files` apuntan a los objetos sintéticos.
  Invoke-Psql @"
insert into auth.users (id, email, encrypted_password, created_at, updated_at)
values ('$owner', 'cleanup_e2e@example.invalid', '', now(), now());
insert into public.projects (id, owner_id, name, created_by, updated_by)
values ('$project', '$owner', 'E2E limpieza', '$owner', '$owner');
insert into public.tasks (id, project_id, created_by, title, start_date, priority)
values ('$task', '$project', '$owner', 'Tarea E2E', '2026-06-01', 'low');
insert into public.transactions (id, owner_id, project_id, type, amount, description, created_by)
values ('$tx', '$owner', '$project', 'expense', 10, 'Gasto E2E', '$owner');

insert into public.files (id, owner_id, project_id, occurrence_id, bucket, storage_path, file_name, uploaded_by)
select 'c4444444-4444-4444-8444-444444444444', '$owner', '$project', o.id,
       'task-evidence', 'cleanup-test/tasks/target.txt', 'target.txt', '$owner'
  from public.task_occurrences o where o.task_id = '$task';

insert into public.files (id, owner_id, project_id, bucket, storage_path, file_name, uploaded_by)
values
  ('c5555555-5555-4555-8555-555555555555', '$owner', '$project',
   'task-evidence', 'cleanup-test/tasks/shared.txt', 'shared.txt', '$owner'),
  ('c6666666-6666-4666-8666-666666666666', '$owner', '$project',
   'task-evidence', 'cleanup-test/tasks/shared.txt', 'shared.txt', '$owner'),
  ('c7777777-7777-4777-8777-777777777777', '$owner', '$project',
   'task-evidence', 'cleanup-test/tasks/missing.txt', 'missing.txt', '$owner'),
  ('c8888888-8888-4888-8888-888888888888', '$owner', null,
   'avatars', 'cleanup-test/avatars/avatar.png', 'avatar.png', '$owner');

insert into public.files (id, owner_id, transaction_id, bucket, storage_path, file_name, uploaded_by)
values ('caaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', '$owner', '$tx',
        'finance-receipts', 'cleanup-test/receipts/receipt.txt', 'receipt.txt', '$owner');
"@

  # 3. Borrados que deben encolar: ocurrencia, transacción, fila huérfana,
  #    avatar (no encola) y una de las dos filas que comparten ruta.
  Invoke-Psql @"
delete from public.task_occurrences where task_id = '$task';
delete from public.transactions where id = '$tx';
delete from public.files where id in (
  'c7777777-7777-4777-8777-777777777777',
  'c8888888-8888-4888-8888-888888888888',
  'c5555555-5555-4555-8555-555555555555'
);
"@

  $jobs = Invoke-Psql @"
select coalesce(string_agg(bucket || '|' || object_path || '|' || status, ',' order by object_path), '')
  from public.storage_cleanup_jobs where object_path like 'cleanup-test/%';
"@
  Assert ($jobs -match "task-evidence\|cleanup-test/tasks/target.txt\|pending") "target encolado"
  Assert ($jobs -match "finance-receipts\|cleanup-test/receipts/receipt.txt\|pending") "receipt encolado"
  Assert ($jobs -match "task-evidence\|cleanup-test/tasks/missing.txt\|pending") "missing encolado"
  Assert ($jobs -match "task-evidence\|cleanup-test/tasks/shared.txt\|pending") "shared encolado"
  Assert ($jobs -notmatch "avatars") "avatar no encolado"

  # 4. Worker: 3 borrados reales, 1 omitido por referencia restante y 1 ya ausente.
  $result = Invoke-Worker $serviceHeaders
  Assert ([int]$result.claimed -eq 4) "worker reclamó 4 trabajos (obtuvo $($result.claimed))"
  Assert ([int]$result.done -eq 3) "worker cerró 3 como done (obtuvo $($result.done))"
  Assert ([int]$result.skipped -eq 1) "worker omitió 1 por still_referenced (obtuvo $($result.skipped))"

  $tasks = Get-Names "task-evidence" "cleanup-test/tasks"
  Assert ($tasks -notcontains "target.txt") "target.txt borrado de Storage"
  Assert ($tasks -notcontains "missing.txt") "missing.txt tratado como éxito"
  Assert ($tasks -contains "shared.txt") "shared.txt conservado mientras otra fila lo referencia"

  $receipts = Get-Names "finance-receipts" "cleanup-test/receipts"
  Assert ($receipts -notcontains "receipt.txt") "receipt.txt borrado de Storage"

  $avatars = Get-Names "avatars" "cleanup-test/avatars"
  Assert ($avatars -contains "avatar.png") "avatar.png conservado"

  $siblings = Get-Names "task-evidence" "cleanup-test/dir"
  Assert ($siblings -contains "sibling.txt") "ruta hermana no afectada (sin borrado por prefijo)"

  $sharedStatus = Invoke-Psql @"
select status || '|' || coalesce(last_error, '')
  from public.storage_cleanup_jobs
 where object_path = 'cleanup-test/tasks/shared.txt';
"@
  Assert ($sharedStatus -match "^skipped\|still_referenced$") "shared quedó skipped por still_referenced"

  # 5. Al borrar la segunda fila, el trabajo se reencola y el objeto desaparece.
  Invoke-Psql @"
delete from public.files where id = 'c6666666-6666-4666-8666-666666666666';
"@
  $result2 = Invoke-Worker $serviceHeaders
  Assert ([int]$result2.claimed -eq 1) "worker reclamó el trabajo reencolado"
  Assert ([int]$result2.done -eq 1) "worker borró shared.txt en la segunda pasada"
  Assert ((Get-Names "task-evidence" "cleanup-test/tasks") -notcontains "shared.txt") "shared.txt ya no existe"

  $doneStatus = Invoke-Psql @"
select status from public.storage_cleanup_jobs
 where object_path = 'cleanup-test/tasks/shared.txt';
"@
  Assert ($doneStatus -eq "done") "shared terminó en done"

  Write-Host "`nPrueba end-to-end de limpieza de Storage superada."
}
finally {
  # Limpieza: datos y objetos sintéticos. No toca objetos reales.
  try {
    Invoke-Psql @"
delete from public.projects where id = '$project';
delete from auth.users where id = '$owner';
delete from public.storage_cleanup_jobs where object_path like 'cleanup-test/%';
"@
  } catch {
    Write-Warning "No se pudieron limpiar las filas sintéticas: $($_.Exception.Message)"
  }
  foreach ($obj in $createdObjects) { Remove-Object $obj[0] $obj[1] }
}
