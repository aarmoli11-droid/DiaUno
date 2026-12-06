<#
.SYNOPSIS
    DiaUno: diagnostico, ejecucion local, compilacion web y despliegue en Firebase Hosting.

.DESCRIPTION
    Unico punto de entrada para el proyecto. Nunca muestra valores del archivo de
    entorno y nunca escribe sobre el. Los defines de Flutter se generan en un JSON
    temporal fuera del repositorio y se eliminan al terminar, incluso si falla.
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet('doctor', 'run', 'build', 'deploy', 'preview', 'help')]
    [string]$Command = 'help',

    [string]$EnvFile = '',

    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$Rest
)

$ErrorActionPreference = 'Continue'

$ProjectRoot = $PSScriptRoot
$ExpectedFirebaseProject = 'flutter1-b1fc8'
$ProductionProjectRef = 'lqxhlsprrgmnosoneggh'
$PreviewChannel = 'visual-fixes'
$PreviewExpires = '7d'
$PublicHostingDir = 'build/web'
$SiteUrl = 'https://flutter1-b1fc8.web.app'
$EnvFilePath = if ([string]::IsNullOrWhiteSpace($EnvFile)) {
    Join-Path $ProjectRoot '.env.local'
}
elseif ([System.IO.Path]::IsPathRooted($EnvFile)) {
    $EnvFile
}
else {
    Join-Path $ProjectRoot $EnvFile
}
$EnvBaseName = [System.IO.Path]::GetFileName($EnvFilePath)
$FirebaseConfig = Join-Path $ProjectRoot 'firebase.json'
$Firebaserc = Join-Path $ProjectRoot '.firebaserc'
$IndexHtml = Join-Path $ProjectRoot 'build/web/index.html'

# Variables que la aplicacion lee en lib/core/config/env.dart.
$AppEnvKeys = @(
    'SUPABASE_URL',
    'SUPABASE_ANON_KEY',
    'SUPABASE_PUBLISHABLE_KEY',
    'SUPABASE_PROJECT_REF',
    'ENABLE_GOOGLE_OAUTH'
)

# Patron solo para nombres. Nunca se imprimen valores.
$SecretNamePattern = 'SERVICE|SECRET|PASSWORD|PRIVATE|DATABASE|DB_|CREDENTIAL'

function Protect-Output {
    param([string]$Text)
    return $Text -replace 'eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+', '<jwt>' `
                  -replace 'sb_secret_[A-Za-z0-9_-]+', '<secreto>' `
                  -replace 'sb_publishable_[A-Za-z0-9_-]+', '<publicable>'
}

function Write-Step {
    param([string]$Message)
    Write-Host "==> $Message" -ForegroundColor Cyan
}

function Write-Ok {
    param([string]$Message)
    Write-Host "[OK] $Message" -ForegroundColor Green
}

function Write-WarnMsg {
    param([string]$Message)
    Write-Host "[AVISO] $Message" -ForegroundColor Yellow
}

function Write-Fail {
    param([string]$Message)
    Write-Host "[ERROR] $Message" -ForegroundColor Red
}

function Fail {
    param([string]$Message)
    throw $Message
}

function Get-ToolPath {
    param([string]$Name)

    $all = @(Get-Command $Name -ErrorAction SilentlyContinue -All)
    if ($all.Count -eq 0) {
        Fail "No se encontro '$Name' en el PATH del sistema."
    }

    foreach ($extension in @('.exe', '.cmd', '.bat', '.ps1')) {
        $hit = $all | Where-Object { [System.IO.Path]::GetExtension($_.Source) -ieq $extension } | Select-Object -First 1
        if ($hit) { return $hit.Source }
    }
    return $all[0].Source
}

function Invoke-Native {
    param(
        [string]$Executable,
        [string[]]$Arguments = @(),
        [string]$Description,
        [switch]$Capture
    )

    Write-Step $Description
    if ($Capture) {
        $previous = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            $output = & $Executable @Arguments 2>&1 | Out-String
        }
        finally {
            $ErrorActionPreference = $previous
        }
        $code = $LASTEXITCODE
        if ($code -ne 0) {
            if (-not [string]::IsNullOrWhiteSpace($output)) {
                Write-Host (Protect-Output -Text $output) -ForegroundColor DarkGray
            }
            Fail "$Description fallo con codigo de salida $code."
        }
        return $output
    }

    & $Executable @Arguments
    $code = $LASTEXITCODE
    if ($code -ne 0) { Fail "$Description fallo con codigo de salida $code." }
}

function Read-EnvFile {
    if (-not (Test-Path -LiteralPath $EnvFilePath -PathType Leaf)) {
        Fail "No se encontro $EnvBaseName en la raiz del proyecto."
    }

    $raw = Get-Content -LiteralPath $EnvFilePath -Raw -Encoding UTF8
    if ([string]::IsNullOrWhiteSpace($raw)) {
        Fail "$EnvBaseName esta vacio."
    }

    $values = @{}
    $firstLine = ($raw -split "`r?`n" | Where-Object {
        $t = $_.Trim()
        $t -ne '' -and -not $t.StartsWith('#') -and -not $t.StartsWith(';')
    } | Select-Object -First 1)

    if ($firstLine -and $firstLine.Trim().StartsWith('{')) {
        $script:EnvFormat = 'JSON'
        try {
            $obj = $raw | ConvertFrom-Json
        }
        catch {
            Fail ("$EnvBaseName parece JSON pero no es valido: " + $_.Exception.Message)
        }
        foreach ($property in $obj.PSObject.Properties) {
            $values[$property.Name] = [string]$property.Value
        }
    }
    else {
        $script:EnvFormat = 'dotenv'
        foreach ($line in ($raw -split "`r?`n")) {
            $text = $line.Trim()
            if ($text -eq '' -or $text.StartsWith('#') -or $text.StartsWith(';')) { continue }
            if ($text.StartsWith('export ')) { $text = $text.Substring(7).Trim() }

            $match = [regex]::Match($text, '^([^=]+)=(.*)$')
            if (-not $match.Success) {
                Fail "Hay una linea no valida en $EnvBaseName; se espera el formato CLAVE=VALOR."
            }
            $key = $match.Groups[1].Value.Trim()
            $value = $match.Groups[2].Value.Trim()
            if ($value.Length -ge 2 -and (
                ($value.StartsWith('"') -and $value.EndsWith('"')) -or
                ($value.StartsWith("'") -and $value.EndsWith("'")))) {
                $value = $value.Substring(1, $value.Length - 2)
            }
            $values[$key] = $value
        }
    }

    if ($values.ContainsKey('ENABLE_GOOGLE_OAUTH')) {
        $values['ENABLE_GOOGLE_OAUTH'] = ([string]$values['ENABLE_GOOGLE_OAUTH']).ToLowerInvariant()
    }
    return $values
}

function Get-JwtRole {
    param([string]$Value)

    $claims = Get-JwtClaims -Value $Value
    if ($claims -and $null -ne $claims.role) { return [string]$claims.role }
    return $null
}

function Get-JwtClaims {
    param([string]$Value)

    if ($Value -notmatch '^eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$') { return $null }
    try {
        $payload = $Value.Split('.')[1].Replace('-', '+').Replace('_', '/')
        while (($payload.Length % 4) -ne 0) { $payload += '=' }
        return ([System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($payload)) | ConvertFrom-Json)
    }
    catch {
        return $null
    }
}

function Get-EnvironmentName {
    param(
        [hashtable]$Values,
        [string]$Path
    )

    $base = [System.IO.Path]::GetFileName($Path).ToLowerInvariant()
    $byName = switch ($base) {
        '.env.local' { 'production' }
        '.env.preprod.local' { 'preprod' }
        '.env.supabase-local' { 'local' }
        default { '' }
    }

    $declared = if ($Values.ContainsKey('DIAUNO_ENVIRONMENT')) {
        ([string]$Values['DIAUNO_ENVIRONMENT']).Trim().ToLowerInvariant()
    }
    else { '' }

    if ($declared -and $declared -notin @('production', 'preprod', 'local')) {
        Fail "DIAUNO_ENVIRONMENT debe ser production, preprod o local (valor no mostrado)."
    }
    if ($declared -and $byName -and $declared -ne $byName) {
        Fail "El archivo $base declara el entorno '$declared', pero por nombre corresponde a '$byName'."
    }
    if ($declared) { return $declared }
    if ($byName) { return $byName }

    Fail "No se puede determinar el entorno de $base. Usa .env.local, .env.preprod.local, .env.supabase-local o define DIAUNO_ENVIRONMENT."
}

function Test-SecretVariable {
    param(
        [string]$Name,
        [string]$Value
    )

    if ($Name -match $SecretNamePattern) { return $true }
    if ($Value -match 'sb_secret_|service_role') { return $true }

    $role = Get-JwtRole -Value $Value
    if ($role -and $role -notin @('anon', 'authenticated')) { return $true }
    return $false
}

function Get-PublicDefines {
    param([hashtable]$Values)

    $defines = @{}
    foreach ($key in $AppEnvKeys) {
        if (-not $Values.ContainsKey($key)) { continue }
        $value = [string]$Values[$key]
        if ([string]::IsNullOrWhiteSpace($value)) { continue }
        if (Test-SecretVariable -Name $key -Value $value) {
            Fail "La variable '$key' parece secreta y no puede inyectarse en Flutter Web."
        }
        $defines[$key] = $value
    }
    return $defines
}

function Assert-RequiredVariables {
    param(
        [hashtable]$Values,
        [string]$Environment
    )

    $errors = @()
    $warnings = @()

    $url = if ($Values.ContainsKey('SUPABASE_URL')) { [string]$Values['SUPABASE_URL'] } else { '' }
    $anon = if ($Values.ContainsKey('SUPABASE_ANON_KEY')) { [string]$Values['SUPABASE_ANON_KEY'] } else { '' }
    $publishable = if ($Values.ContainsKey('SUPABASE_PUBLISHABLE_KEY')) { [string]$Values['SUPABASE_PUBLISHABLE_KEY'] } else { '' }
    $projectRef = if ($Values.ContainsKey('SUPABASE_PROJECT_REF')) { [string]$Values['SUPABASE_PROJECT_REF'] } else { '' }
    $loopbackHosts = @('127.0.0.1', 'localhost', '::1')

    if ([string]::IsNullOrWhiteSpace($url)) {
        $errors += 'Falta SUPABASE_URL o esta vacia.'
    }
    else {
        $uri = $null
        try { $uri = [Uri]$url } catch { $errors += 'SUPABASE_URL no es una URL valida.' }
        if ($uri -and -not $uri.IsAbsoluteUri) { $errors += 'SUPABASE_URL debe ser absoluta.' }

        if ($uri -and $uri.IsAbsoluteUri) {
            if ($Environment -eq 'local') {
                if ($uri.Scheme -ne 'http') {
                    $errors += 'El entorno local debe usar http:// (solo loopback).'
                }
                if ($uri.Host -notin $loopbackHosts) {
                    $errors += 'El entorno local solo admite 127.0.0.1, localhost o ::1.'
                }
            }
            else {
                if ($uri.Scheme -ne 'https') {
                    $errors += 'Los entornos remotos deben usar https://.'
                }
                if ($uri.Host -in $loopbackHosts) {
                    $errors += 'Un entorno remoto no puede apuntar a loopback.'
                }
                if ($uri.Host -notmatch '\.supabase\.co$') {
                    $errors += 'SUPABASE_URL debe apuntar a <ref>.supabase.co.'
                }
                elseif ([string]::IsNullOrWhiteSpace($projectRef)) {
                    $errors += 'Falta SUPABASE_PROJECT_REF; es obligatoria para verificar el proyecto.'
                }
                else {
                    $hostRef = $uri.Host -replace '\.supabase\.co$', ''
                    if ($hostRef -ne $projectRef) {
                        $errors += 'SUPABASE_PROJECT_REF no coincide con el host de SUPABASE_URL.'
                    }
                }
                if ($Environment -eq 'production' -and $projectRef -and $projectRef -ne $ProductionProjectRef) {
                    $errors += "El entorno production debe usar el proyecto $ProductionProjectRef."
                }
                if ($Environment -eq 'preprod' -and $projectRef -eq $ProductionProjectRef) {
                    $errors += 'El entorno preprod no puede usar el proyecto de produccion.'
                }
            }
        }
    }

    if ([string]::IsNullOrWhiteSpace($anon) -and [string]::IsNullOrWhiteSpace($publishable)) {
        $errors += 'Falta una clave publica: SUPABASE_PUBLISHABLE_KEY o SUPABASE_ANON_KEY.'
    }
    if ([string]::IsNullOrWhiteSpace($anon)) {
        $warnings += 'SUPABASE_ANON_KEY no esta definida (legacy).'
    }
    if ([string]::IsNullOrWhiteSpace($publishable)) {
        $warnings += 'SUPABASE_PUBLISHABLE_KEY no esta definida; se usara la clave anon.'
    }
    if ([string]::IsNullOrWhiteSpace($projectRef) -and $Environment -eq 'local') {
        $warnings += 'SUPABASE_PROJECT_REF no esta definida (opcional en local).'
    }
    if (-not $Values.ContainsKey('ENABLE_GOOGLE_OAUTH')) {
        $warnings += 'ENABLE_GOOGLE_OAUTH no esta definida; la app usa false por defecto.'
    }

    foreach ($name in @('SUPABASE_ANON_KEY', 'SUPABASE_PUBLISHABLE_KEY')) {
        $key = if ($Values.ContainsKey($name)) { [string]$Values[$name] } else { '' }
        if ([string]::IsNullOrWhiteSpace($key)) { continue }

        $claims = Get-JwtClaims -Value $key
        $isPublishable = $key -match '^sb_publishable_'

        if (-not $claims -and -not $isPublishable) {
            $errors += "$name no tiene formato de clave publica (JWT anon o sb_publishable_)."
            continue
        }
        if ($claims) {
            $role = [string]$claims.role
            if ($role -ne 'anon') {
                $errors += "$name no es una clave anon (rol no permitido)."
            }
            if ($Environment -ne 'local' -and $projectRef -and $claims.PSObject.Properties.Name -contains 'ref') {
                if ([string]$claims.ref -ne $projectRef) {
                    $errors += "$name pertenece a otro proyecto Supabase."
                }
            }
        }
    }

    # Falla si alguna variable que se va a inyectar parece secreta.
    $null = Get-PublicDefines -Values $Values

    return @{ Errors = $errors; Warnings = $warnings }
}

function Assert-ProjectLayout {
    $required = @('pubspec.yaml', 'firebase.json', '.firebaserc', 'lib\core\config\env.dart')
    foreach ($relative in $required) {
        if (-not (Test-Path -LiteralPath (Join-Path $ProjectRoot $relative) -PathType Leaf)) {
            Fail "Falta el archivo del proyecto: $relative"
        }
    }

    $pubspec = Get-Content -LiteralPath (Join-Path $ProjectRoot 'pubspec.yaml') -Raw
    if ($pubspec -notmatch '(?m)^name:\s*diauno\s*$') {
        Fail 'pubspec.yaml no corresponde al proyecto DiaUno.'
    }
    Write-Ok "Proyecto DiaUno localizado en $ProjectRoot"
}

function Assert-FirebaseConfig {
    try {
        $config = Get-Content -LiteralPath $FirebaseConfig -Raw | ConvertFrom-Json
    }
    catch {
        Fail 'firebase.json no es un JSON valido.'
    }
    if ([string]$config.hosting.public -ne $PublicHostingDir) {
        Fail "firebase.json debe publicar '$PublicHostingDir'."
    }
    Write-Ok "firebase.json publica $PublicHostingDir"
}

function Assert-FirebaseProject {
    try {
        $config = Get-Content -LiteralPath $Firebaserc -Raw | ConvertFrom-Json
    }
    catch {
        Fail '.firebaserc no es un JSON valido.'
    }
    $default = [string]$config.projects.default
    if ($default -ne $ExpectedFirebaseProject) {
        Fail "El proyecto Firebase configurado no es $ExpectedFirebaseProject."
    }
    Write-Ok "Proyecto Firebase confirmado: $ExpectedFirebaseProject"
}

function Assert-GitIgnore {
    $git = Get-ToolPath -Name 'git'
    if (-not (Test-Path -LiteralPath $EnvFilePath -PathType Leaf)) {
        Fail "No existe $EnvBaseName; no se puede verificar su exclusion de Git."
    }
    $null = & $git -C $ProjectRoot check-ignore -q -- $EnvBaseName 2>&1
    if ($LASTEXITCODE -ne 0) {
        Fail "$EnvBaseName no esta excluido de Git."
    }
    Write-Ok "$EnvBaseName esta excluido de Git"
}

function Assert-FirebaseAuth {
    $firebase = Get-ToolPath -Name 'firebase'
    $output = Invoke-Native -Executable $firebase -Arguments @('login:list', '--json') -Description 'Verificando autenticacion de Firebase' -Capture

    try {
        $result = $output | ConvertFrom-Json
        $loggedIn = ($result.status -eq 'success' -and @($result.result).Count -gt 0)
    }
    catch {
        $loggedIn = ($output -match 'Logged in as')
    }
    if (-not $loggedIn) {
        Fail 'Firebase CLI no tiene una sesion autenticada. Ejecuta: firebase login'
    }
    Write-Ok 'Firebase CLI autenticado'
}

function New-TempDefineFile {
    param([hashtable]$Values)

    $defines = Get-PublicDefines -Values $Values
    if ($defines.Count -eq 0) {
        Fail 'No hay variables publicas para inyectar en Flutter.'
    }

    $json = $defines | ConvertTo-Json -Compress -Depth 4
    $path = Join-Path ([System.IO.Path]::GetTempPath()) ("diauno-env-{0}.json" -f [guid]::NewGuid().ToString('N'))
    $encoding = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($path, $json, $encoding)

    # El archivo solo contiene credenciales publicas, pero se restringe al usuario actual.
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent().Name
        $rule = New-Object System.Security.AccessControl.FileSystemAccessRule($identity, 'FullControl', 'Allow')
        $acl = Get-Acl -LiteralPath $path
        $acl.SetAccessRuleProtection($true, $false)
        $acl.SetAccessRule($rule)
        Set-Acl -LiteralPath $path -AclObject $acl
    }
    catch {
        Write-WarnMsg 'No se pudo restringir el ACL del archivo temporal; se eliminara al terminar.'
    }

    Write-Step "JSON temporal creado fuera del repositorio con $($defines.Count) variables publicas."
    return $path
}

function Remove-TempDefineFile {
    param([string]$Path)

    if ([string]::IsNullOrWhiteSpace($Path)) { return }
    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        try {
            Remove-Item -LiteralPath $Path -Force -ErrorAction Stop
            Write-Ok 'Archivo temporal eliminado.'
        }
        catch {
            Write-WarnMsg "No se pudo eliminar el archivo temporal: $($_.Exception.Message)"
        }
    }
}

function Clear-PreviousBuild {
    $buildDir = Join-Path $ProjectRoot 'build/web'
    if (Test-Path -LiteralPath $buildDir) {
        Write-Step 'Eliminando build/web anterior para no reutilizar artefactos.'
        Remove-Item -LiteralPath $buildDir -Recurse -Force -ErrorAction Stop
    }
    if (Test-Path -LiteralPath $buildDir) {
        Fail 'No se pudo eliminar build/web; se aborta para no publicar un build antiguo.'
    }
    $script:BuildStarted = Get-Date
}

function Assert-BundleMatchesEnv {
    param(
        [hashtable]$Values,
        [string]$Environment
    )

    $buildDir = Join-Path $ProjectRoot 'build/web'
    if (-not (Test-Path -LiteralPath $buildDir -PathType Container)) {
        Fail 'No existe build/web para verificar.'
    }

    $files = @(Get-ChildItem -LiteralPath $buildDir -Recurse -File |
        Where-Object { $_.Extension -in @('.js', '.mjs', '.json', '.html') })
    if ($files.Count -eq 0) {
        Fail 'build/web no contiene archivos verificables.'
    }

    $content = ($files | ForEach-Object { [System.IO.File]::ReadAllText($_.FullName) }) -join "`n"
    $expectedUrl = [string]$Values['SUPABASE_URL']
    $expectedRef = if ($Values.ContainsKey('SUPABASE_PROJECT_REF')) { [string]$Values['SUPABASE_PROJECT_REF'] } else { '' }

    if (-not $content.Contains($expectedUrl)) {
        Fail 'El bundle no contiene la SUPABASE_URL configurada; revisa dart-define-from-file.'
    }

    $remoteRefs = @([regex]::Matches($content, 'https://([a-z0-9-]{10,50})\.supabase\.co') |
        ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)

    if ($Environment -eq 'local') {
        if ($remoteRefs.Count -gt 0) {
            Fail "Un build local contiene referencias a Supabase remoto: $($remoteRefs -join ', ')."
        }
    }
    else {
        if ([string]::IsNullOrWhiteSpace($expectedRef)) {
            Fail 'Falta SUPABASE_PROJECT_REF para verificar el bundle.'
        }
        if (-not ($remoteRefs -contains $expectedRef)) {
            Fail "El bundle no contiene el ref esperado $expectedRef."
        }
        $foreign = @($remoteRefs | Where-Object { $_ -ne $expectedRef })
        if ($foreign.Count -gt 0) {
            Fail "El bundle contiene otros proyectos Supabase: $($foreign -join ', ')."
        }
    }

    $publicKey = if (-not [string]::IsNullOrWhiteSpace([string]$Values['SUPABASE_PUBLISHABLE_KEY'])) {
        [string]$Values['SUPABASE_PUBLISHABLE_KEY']
    }
    else {
        [string]$Values['SUPABASE_ANON_KEY']
    }
    if ([string]::IsNullOrWhiteSpace($publicKey) -or -not $content.Contains($publicKey)) {
        Fail 'El bundle no contiene la clave publica configurada; podria estar usando otra.'
    }

    # Ningun valor no publico del archivo de entorno debe terminar en el bundle.
    $ignored = @('DIAUNO_ENVIRONMENT', 'SUPABASE_PROJECT_REF', 'SUPABASE_URL') + $AppEnvKeys
    foreach ($key in $Values.Keys) {
        if ($key -in $ignored) { continue }
        $value = [string]$Values[$key]
        if ($value.Length -lt 8) { continue }
        if ($value -in @('true', 'false', 'production', 'preprod', 'local')) { continue }
        if ($content.Contains($value)) {
            Fail "El bundle contiene el valor de la variable sensible '$key'."
        }
    }
    if ($content -match 'sb_secret_') {
        # La libreria de Supabase incluye el prefijo como constante interna, asi
        # que solo se comprueban los valores reales del archivo de entorno.
        Write-Step 'Aviso: el bundle menciona el prefijo sb_secret_ como constante de libreria.'
    }

    if ($script:BuildStarted -and (Test-Path -LiteralPath $IndexHtml -PathType Leaf)) {
        $written = (Get-Item -LiteralPath $IndexHtml).LastWriteTime
        if ($written -lt $script:BuildStarted.AddSeconds(-60)) {
            Fail 'build/web/index.html es anterior a esta ejecucion; el build no es fresco.'
        }
    }

    Write-Ok "Bundle verificado para '$Environment' ($($files.Count) archivos; sin otros proyectos ni secretos)."
}

function Invoke-FlutterWebBuild {
    param([string]$TempDefinePath)

    Clear-PreviousBuild
    Invoke-Native -Executable $script:Fly -Arguments @(
        'build', 'web', '--release', "--dart-define-from-file=$TempDefinePath"
    ) -Description 'Compilando Flutter Web (release)' -Capture | Out-Null

    if (-not (Test-Path -LiteralPath $IndexHtml -PathType Leaf)) {
        Fail 'No se genero build/web/index.html.'
    }
    Write-Ok 'Compilacion web verificada: build/web/index.html'
}

function Assert-Ready {
    param([switch]$NeedFirebase)

    $script:Fly = Get-ToolPath -Name 'flutter'
    $null = Get-ToolPath -Name 'dart'
    if ($NeedFirebase) {
        $script:Firebase = Get-ToolPath -Name 'firebase'
    }

    Assert-ProjectLayout

    $values = Read-EnvFile
    $script:Environment = Get-EnvironmentName -Values $values -Path $EnvFilePath
    $check = Assert-RequiredVariables -Values $values -Environment $script:Environment
    foreach ($warning in $check.Warnings) { Write-WarnMsg $warning }
    foreach ($error in $check.Errors) { Fail $error }
    Write-Ok "Entorno '$script:Environment' validado desde $EnvBaseName (valores no mostrados)."
    return $values
}

function Invoke-Doctor {
    $issues = New-Object System.Collections.Generic.List[string]

    function Test-Step {
        param([string]$Name, [scriptblock]$Action)
        try {
            & $Action
            Write-Ok $Name
        }
        catch {
            $message = $_.Exception.Message
            $issues.Add("$Name`: $message")
            Write-Fail "$Name`: $message"
        }
    }

    Write-Step 'Diagnostico de DiaUno'

    Test-Step 'Herramientas instaladas' {
        $script:Fly = Get-ToolPath -Name 'flutter'
        $null = Get-ToolPath -Name 'dart'
        $null = Get-ToolPath -Name 'firebase'
        $null = Get-ToolPath -Name 'git'
    }

    Test-Step 'Estructura del proyecto' { Assert-ProjectLayout }
    Test-Step "Archivo $EnvBaseName" {
        $script:DoctorValues = Read-EnvFile
        $script:DoctorEnvironment = Get-EnvironmentName -Values $script:DoctorValues -Path $EnvFilePath
    }
    Test-Step 'Variables requeridas' {
        if (-not $script:DoctorValues) { Fail "No se pudo leer $EnvBaseName." }
        $check = Assert-RequiredVariables -Values $script:DoctorValues -Environment $script:DoctorEnvironment
        foreach ($warning in $check.Warnings) { Write-WarnMsg $warning }
        foreach ($error in $check.Errors) { Fail $error }
        Write-Host "   Entorno detectado: $script:DoctorEnvironment (valores no mostrados)."
    }
    Test-Step 'Secretos excluidos de Flutter Web' {
        if (-not $script:DoctorValues) { Fail "No se pudo leer $EnvBaseName." }
        $excluded = @($script:DoctorValues.Keys | Where-Object {
            $_ -match $SecretNamePattern -and $_ -notin $AppEnvKeys
        })
        if ($excluded.Count -gt 0) {
            Write-WarnMsg "Variables sensibles detectadas y NO inyectadas: $($excluded -join ', ')."
        }
        else {
            Write-Host "   No hay variables sensibles adicionales en $EnvBaseName."
        }
    }
    Test-Step 'firebase.json' { Assert-FirebaseConfig }
    Test-Step 'Proyecto Firebase' { Assert-FirebaseProject }
    Test-Step 'Exclusion Git del archivo de entorno' { Assert-GitIgnore }

    if ($issues.Count -gt 0) {
        Write-Fail "Diagnostico terminado con $($issues.Count) problema(s)."
        return $false
    }
    Write-Ok 'Diagnostico sin errores.'
    return $true
}

function Invoke-Run {
    param([string[]]$ExtraArguments)

    $values = Assert-Ready
    $temp = New-TempDefineFile -Values $Values
    try {
        Write-Step 'Iniciando Flutter en Chrome...'
        & $script:Fly run -d chrome "--dart-define-from-file=$temp" @ExtraArguments
        $code = $LASTEXITCODE
        if ($code -ne 0) { Fail "flutter run termino con codigo de salida $code." }
        Write-Ok 'flutter run finalizo correctamente.'
    }
    finally {
        Remove-TempDefineFile -Path $temp
    }
}

function Invoke-Build {
    param([string[]]$ExtraArguments)

    $values = Assert-Ready
    $temp = New-TempDefineFile -Values $Values
    try {
        if ($ExtraArguments.Count -gt 0) {
            Clear-PreviousBuild
            Invoke-Native -Executable $script:Fly -Arguments (@(
                'build', 'web', '--release', "--dart-define-from-file=$temp"
            ) + $ExtraArguments) -Description 'Compilando Flutter Web (release)' -Capture | Out-Null
        }
        else {
            Invoke-FlutterWebBuild -TempDefinePath $temp
        }
        if (-not (Test-Path -LiteralPath $IndexHtml -PathType Leaf)) {
            Fail 'No se genero build/web/index.html.'
        }
        Assert-BundleMatchesEnv -Values $values -Environment $script:Environment
        Write-Ok 'Compilacion web finalizada correctamente.'
    }
    finally {
        Remove-TempDefineFile -Path $temp
    }
}

function Invoke-Deploy {
    $values = Assert-Ready -NeedFirebase
    if ($script:Environment -ne 'production' -or $EnvBaseName -ne '.env.local') {
        Fail 'deploy solo publica produccion y exige -EnvFile .env.local.'
    }
    Assert-FirebaseConfig
    Assert-FirebaseProject
    Assert-FirebaseAuth

    $temp = New-TempDefineFile -Values $values
    try {
        Invoke-FlutterWebBuild -TempDefinePath $temp

        if (-not (Test-Path -LiteralPath $IndexHtml -PathType Leaf)) {
            Fail 'No se genero build/web/index.html; no se desplegara.'
        }
        Assert-BundleMatchesEnv -Values $values -Environment $script:Environment

        $output = Invoke-Native -Executable $script:Firebase -Arguments @(
            'deploy', '--only', 'hosting', '--project', $ExpectedFirebaseProject
        ) -Description "Desplegando Hosting en $ExpectedFirebaseProject" -Capture

        if ($output -notmatch 'Deploy complete!' -and $output -notmatch [regex]::Escape($SiteUrl)) {
            Fail 'Firebase termino sin confirmar el despliegue.'
        }

        Write-Ok "Despliegue confirmado. Sitio publicado en $SiteUrl"
    }
    finally {
        Remove-TempDefineFile -Path $temp
    }
}

function Invoke-Preview {
    $values = Assert-Ready -NeedFirebase
    if ($script:Environment -ne 'preprod' -or $EnvBaseName -ne '.env.preprod.local') {
        Fail 'preview exige -EnvFile .env.preprod.local; nunca publica produccion.'
    }
    Assert-FirebaseConfig
    Assert-FirebaseProject
    Assert-FirebaseAuth

    $temp = New-TempDefineFile -Values $values
    try {
        Invoke-FlutterWebBuild -TempDefinePath $temp

        if (-not (Test-Path -LiteralPath $IndexHtml -PathType Leaf)) {
            Fail 'No se genero build/web/index.html; no se publicara el canal Preview.'
        }
        Assert-BundleMatchesEnv -Values $values -Environment $script:Environment

        $output = Invoke-Native -Executable $script:Firebase -Arguments @(
            'hosting:channel:deploy', $PreviewChannel,
            '--project', $ExpectedFirebaseProject,
            '--expires', $PreviewExpires
        ) -Description "Publicando canal Preview '$PreviewChannel' (expira en $PreviewExpires)" -Capture

        # Firebase anade un sufijo aleatorio a la URL del canal, por ejemplo
        # https://proyecto--canal-bpgbztmr.web.app; se toma la URL real del
        # resultado en lugar de reconstruirla.
        $deployedUrl = $null
        $previewPattern = "https://$([regex]::Escape($ExpectedFirebaseProject))--$([regex]::Escape($PreviewChannel))-[a-z0-9]+\.web\.app"
        $previewMatch = [regex]::Match($output, $previewPattern)
        if ($previewMatch.Success) {
            $deployedUrl = $previewMatch.Value
        }
        elseif ($output -notmatch 'Channel') {
            Fail 'Firebase termino sin confirmar el canal Preview.'
        }

        if ($deployedUrl) {
            Write-Ok "Canal Preview publicado: $deployedUrl (expira en $PreviewExpires)"
        }
        else {
            Write-Ok "Canal Preview publicado (expira en $PreviewExpires); consulta la URL con: firebase hosting:channel:list --project $ExpectedFirebaseProject"
        }
    }
    finally {
        Remove-TempDefineFile -Path $temp
    }
}

function Show-Help {
    Write-Host 'Uso: .\diauno.ps1 <comando> [-EnvFile <archivo>] [argumentos adicionales]'
    Write-Host ''
    Write-Host 'Archivos de entorno (ignorados por Git):'
    Write-Host '  .env.local            produccion (por defecto)'
    Write-Host '  .env.preprod.local    preproduccion remota'
    Write-Host '  .env.supabase-local   Supabase local en loopback'
    Write-Host ''
    Write-Host 'Comandos:'
    Write-Host '  doctor   Comprueba herramientas, configuracion, variables y seguridad.'
    Write-Host '  run      Ejecuta Flutter en Chrome con el entorno seleccionado.'
    Write-Host '  build    Compila Flutter Web en release y verifica el bundle.'
    Write-Host '  deploy   Compila y despliega produccion (solo .env.local).'
    Write-Host '  preview  Compila preprod y publica el canal visual-fixes (7d).'
    Write-Host '  help     Muestra esta ayuda.'
}

$exitCode = 0
$previousLocation = Get-Location
try {
    Set-Location -LiteralPath $ProjectRoot
    switch ($Command.ToLowerInvariant()) {
        'doctor' { if (-not (Invoke-Doctor)) { $exitCode = 1 } }
        'run' { Invoke-Run -ExtraArguments @($Rest) }
        'build' { Invoke-Build -ExtraArguments @($Rest) }
        'deploy' { Invoke-Deploy }
        'preview' { Invoke-Preview }
        default { Show-Help }
    }
}
catch {
    Write-Fail $_.Exception.Message
    $exitCode = 1
}
finally {
    Set-Location -LiteralPath $previousLocation.Path
}

exit $exitCode
