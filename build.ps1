<#
.SYNOPSIS
  Build, test, pack and e2e-verify Kraftvaerk.Umbraco.Headless.BlockPreview (Kraftvaerk package standard v1).

.DESCRIPTION
  ./build.ps1 build                          npm ci + extension build, dotnet build -c Release (net10.0 + net11.0)
  ./build.ps1 test                           unit tests: net10.0 @ Umbraco 17.8.3, net10.0 @ 18.3.3, net11.0 @ 19.0.0-rc4
  ./build.ps1 pack                           dotnet pack -> artifacts/nupkg, then validate the nupkg
  ./build.ps1 run -Umbraco 17|18|19 [-Package]
                                             run a dev site (and the example frontend); -Package = against the packed nupkg
  ./build.ps1 e2e [-Umbraco 17,18,19] [-ProjectReference]
                                             per version: start example frontend + site, run Playwright, stop both.
                                             Default: all three versions, against the packed nupkg (packs if missing).
  ./build.ps1 verify                         clean-sites -> build -> test -> pack -> e2e (all versions, nupkg).
                                             Exit code 0 only if everything passed. Summary: artifacts/verify-summary.md
  ./build.ps1 clean-sites                    delete the dev sites' databases so the next run reinstalls and re-imports uSync

  Works in Windows PowerShell 5.1 and PowerShell 7. Needs the .NET 11 SDK (global.json) and Node.js 20+ (npm on PATH).
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet('build', 'test', 'pack', 'run', 'e2e', 'verify', 'clean-sites')]
    [string] $Command = 'build',

    # 17, 18 and/or 19. Also accepts "17,18" as one string (powershell -File passes lists that way).
    [string[]] $Umbraco,

    # run: use the packed nupkg instead of the project reference. e2e always uses the nupkg unless -ProjectReference.
    [switch] $Package,

    # e2e: test the dev loop (ProjectReference) instead of the packed nupkg.
    [switch] $ProjectReference,

    [string] $Configuration = 'Release'
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

$Root = $PSScriptRoot
$PackageId = 'Kraftvaerk.Umbraco.Headless.BlockPreview'
$PackageProject = Join-Path $Root 'src\Kraftvaerk.Umbraco.Headless.BlockPreview\Kraftvaerk.Umbraco.Headless.BlockPreview.csproj'
$ExtensionDir = Join-Path $Root 'src\Kraftvaerk.Umbraco.Headless.BlockPreview.Extension'
$TestProject = Join-Path $Root 'tests\Kraftvaerk.Umbraco.Headless.BlockPreview.Tests\Kraftvaerk.Umbraco.Headless.BlockPreview.Tests.csproj'
$E2eDir = Join-Path $Root 'tests\e2e'
$FrontendDir = Join-Path $Root 'example-preview-frontend'
$Artifacts = Join-Path $Root 'artifacts'
$NupkgDir = Join-Path $Artifacts 'nupkg'
$LogDir = Join-Path $Artifacts 'logs'

# Port block 442xx / 542xx / 32xx (see STANDARD.md).
$Versions = @(17, 18, 19)
$Sites = @{
    '17' = @{ Version = 17; Tfm = 'net10.0'; Umbraco = '17.8.3';     Https = 44217; Http = 54217; Frontend = 3217 }
    '18' = @{ Version = 18; Tfm = 'net10.0'; Umbraco = '18.3.3';     Https = 44218; Http = 54218; Frontend = 3218 }
    '19' = @{ Version = 19; Tfm = 'net11.0'; Umbraco = '19.0.0-rc4'; Https = 44219; Http = 54219; Frontend = 3219 }
}

# Expected nuspec dependency ranges per TFM (keep in sync with the package csproj).
$ExpectedUmbracoRanges = @{ 'net10.0' = '[17.5.0, 19.0.0)'; 'net11.0' = '[19.0.0-rc4, 20.0.0)' }

# ---------------------------------------------------------------------------------------------- helpers

function Write-Step([string] $text) { Write-Host ''; Write-Host "==> $text" -ForegroundColor Cyan }

function Invoke-Native {
    param([string] $What, [scriptblock] $Block)
    # Send tool output to the console, never down the pipeline: callers return objects (e.g. a Process) and stray
    # npm/dotnet lines would turn those into arrays.
    & $Block | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "$What failed (exit code $LASTEXITCODE)." }
}

function Get-PackageVersion {
    [xml] $props = Get-Content (Join-Path $Root 'Directory.Build.props') -Raw
    $pg = $props.Project.PropertyGroup | Where-Object { $_.SelectSingleNode('VersionPrefix') } | Select-Object -First 1
    $v = $pg.VersionPrefix.Trim()
    $suffix = $pg.SelectSingleNode('VersionSuffix')
    if ($suffix -and $suffix.InnerText.Trim()) { $v = "$v-$($suffix.InnerText.Trim())" }
    return $v
}

function Assert-Npm {
    if (-not (Get-Command npm -ErrorAction SilentlyContinue)) {
        throw 'npm was not found on PATH. Install Node.js 20 or newer (and make sure node/npm are on PATH for this shell).'
    }
}

function Get-SiteDir([int] $v) { Join-Path $Root "sites\v$v" }

function Resolve-Versions([string[]] $requested) {
    $list = @($requested | ForEach-Object { "$_" -split '[,; ]+' } | Where-Object { $_ })
    if ($list.Count -eq 0) { return $Versions }
    foreach ($v in $list) { if (-not $Sites.ContainsKey("$v")) { throw "Unknown Umbraco version '$v'. Use 17, 18 or 19." } }
    return @($list | ForEach-Object { [int]$_ })
}

function Test-PortListening([int] $port) {
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $async = $client.BeginConnect('127.0.0.1', $port, $null, $null)
        if ($async.AsyncWaitHandle.WaitOne(300)) { $client.EndConnect($async); return $true }
        return $false
    }
    catch { return $false }
    finally { $client.Close() }
}

function Wait-HttpReady([string] $url, [System.Diagnostics.Process] $process, [int] $timeoutSeconds, [string] $log) {
    Add-Type -AssemblyName System.Net.Http
    $handler = New-Object System.Net.Http.HttpClientHandler
    $handler.AllowAutoRedirect = $false
    $http = New-Object System.Net.Http.HttpClient($handler)
    $http.Timeout = [TimeSpan]::FromSeconds(10)
    $deadline = (Get-Date).AddSeconds($timeoutSeconds)
    try {
        while ((Get-Date) -lt $deadline) {
            if ($process -and $process.HasExited) { throw "Process exited (code $($process.ExitCode)) before $url answered. See $log" }
            try {
                $res = $http.GetAsync($url).GetAwaiter().GetResult()
                if ([int]$res.StatusCode -lt 500) { return }
            }
            catch { }
            Start-Sleep -Seconds 2
        }
        throw "$url did not answer within $timeoutSeconds seconds. See $log"
    }
    finally { $http.Dispose() }
}

function Start-Background {
    param([string] $FilePath, [string[]] $Arguments, [string] $WorkingDirectory, [hashtable] $Environment, [string] $LogName)
    New-Item -ItemType Directory -Force $LogDir | Out-Null
    $out = Join-Path $LogDir "$LogName.log"
    $err = Join-Path $LogDir "$LogName.err.log"
    $saved = @{}
    foreach ($k in $Environment.Keys) { $saved[$k] = [Environment]::GetEnvironmentVariable($k); [Environment]::SetEnvironmentVariable($k, $Environment[$k]) }
    try {
        $p = Start-Process -FilePath $FilePath -ArgumentList $Arguments -WorkingDirectory $WorkingDirectory `
            -RedirectStandardOutput $out -RedirectStandardError $err -PassThru -WindowStyle Hidden
    }
    finally {
        foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }
    }
    Write-Host "    started $LogName (pid $($p.Id)), log: $out"
    return [System.Diagnostics.Process] $p
}

function Stop-Background([System.Diagnostics.Process] $p, [string] $name) {
    if ($p -and -not $p.HasExited) {
        Write-Host "    stopping $name (pid $($p.Id))"
        # Only ever the process tree this script started.
        $ErrorActionPreference = 'Continue'
        & taskkill.exe /PID $p.Id /T /F 2>&1 | Out-Null
        if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
    }
}

function Install-NpmDependencies([string] $dir) {
    Assert-Npm
    Push-Location $dir
    try { Invoke-Native "npm ci in $dir" { npm ci --no-audit --no-fund } }
    finally { Pop-Location }
}

# ---------------------------------------------------------------------------------------------- commands

function Invoke-Build {
    Write-Step 'build: backoffice extension (npm ci + vite) and package (net10.0 + net11.0)'
    Install-NpmDependencies $ExtensionDir
    Invoke-Native 'dotnet build (package)' { dotnet build $PackageProject -c $Configuration }
    Invoke-Native 'dotnet build (tests)' { dotnet build $TestProject -c $Configuration }
}

$script:UnitResults = @()

function Invoke-Test {
    Write-Step 'test: unit tests for Umbraco 17, 18 and 19'
    $resultsDir = Join-Path $Artifacts 'test-results'
    if (Test-Path $resultsDir) { Remove-Item $resultsDir -Recurse -Force }
    $legs = @(
        @{ Name = 'v17'; Tfm = 'net10.0'; Umbraco = $Sites['17'].Umbraco },
        @{ Name = 'v18'; Tfm = 'net10.0'; Umbraco = $Sites['18'].Umbraco },
        @{ Name = 'v19'; Tfm = 'net11.0'; Umbraco = $Sites['19'].Umbraco }
    )
    $failed = @()
    foreach ($leg in $legs) {
        Write-Host ''
        Write-Host "--- $($leg.Name): $($leg.Tfm) @ Umbraco $($leg.Umbraco)" -ForegroundColor Yellow
        $trx = "unit-$($leg.Name).trx"
        & dotnet test $TestProject -c $Configuration -f $leg.Tfm "-p:UmbracoCmsVersion=$($leg.Umbraco)" `
            --results-directory $resultsDir --logger "trx;LogFileName=$trx" --logger 'console;verbosity=minimal'
        $code = $LASTEXITCODE
        $counters = $null
        $trxPath = Join-Path $resultsDir $trx
        if (Test-Path $trxPath) {
            [xml] $x = Get-Content $trxPath -Raw
            $counters = $x.TestRun.ResultSummary.Counters
        }
        $script:UnitResults += [pscustomobject]@{
            Leg = $leg.Name; Tfm = $leg.Tfm; Umbraco = $leg.Umbraco; ExitCode = $code
            Total = if ($counters) { [int]$counters.total } else { 0 }
            Passed = if ($counters) { [int]$counters.passed } else { 0 }
            Failed = if ($counters) { [int]$counters.failed } else { 0 }
        }
        if ($code -ne 0) { $failed += $leg.Name }
    }
    $script:UnitResults | Format-Table -AutoSize | Out-String | Write-Host
    if ($failed.Count -gt 0) { throw "Unit tests failed for: $($failed -join ', ')" }
}

$script:PackInfo = $null

function Invoke-Pack {
    Write-Step 'pack: dotnet pack -> artifacts/nupkg'
    Assert-Npm
    if (-not (Test-Path (Join-Path $ExtensionDir 'node_modules'))) { Install-NpmDependencies $ExtensionDir }
    New-Item -ItemType Directory -Force $NupkgDir | Out-Null
    Get-ChildItem $NupkgDir -Filter "$PackageId.*" -ErrorAction SilentlyContinue | Remove-Item -Force
    Invoke-Native 'dotnet pack' { dotnet pack $PackageProject -c $Configuration -o $NupkgDir }
    Test-Package
}

function Test-Package {
    $version = Get-PackageVersion
    $nupkg = Join-Path $NupkgDir "$PackageId.$version.nupkg"
    Write-Step "pack: validating $nupkg"
    if (-not (Test-Path $nupkg)) { throw "Expected $nupkg to exist." }

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [System.IO.Compression.ZipFile]::OpenRead($nupkg)
    try {
        $entries = @($zip.Entries | ForEach-Object { $_.FullName })
        $problems = @()
        $required = @(
            'lib/net10.0/Kraftvaerk.Umbraco.Headless.BlockPreview.Backend.dll',
            'lib/net11.0/Kraftvaerk.Umbraco.Headless.BlockPreview.Backend.dll',
            'staticwebassets/App_Plugins/Kraftvaerk.Umbraco.Headless.BlockPreview/umbraco-package.json',
            'staticwebassets/App_Plugins/Kraftvaerk.Umbraco.Headless.BlockPreview/dist.js',
            'buildTransitive/Kraftvaerk.Umbraco.Headless.BlockPreview.targets',
            'buildTransitive/Kraftvaerk.Umbraco.Headless.BlockPreview.props',
            'appsettings-schema.headlessBlockPreview.json',
            'README.md',
            'logo.png'
        )
        foreach ($r in $required) { if ($entries -notcontains $r) { $problems += "missing $r" } }

        $nuspecEntry = $zip.Entries | Where-Object { $_.FullName -like '*.nuspec' } | Select-Object -First 1
        $reader = New-Object System.IO.StreamReader($nuspecEntry.Open())
        [xml] $nuspec = $reader.ReadToEnd(); $reader.Close()
        $ns = New-Object System.Xml.XmlNamespaceManager($nuspec.NameTable)
        $ns.AddNamespace('n', $nuspec.DocumentElement.NamespaceURI)
        if ($nuspec.SelectSingleNode('//n:metadata/n:version', $ns).InnerText -ne $version) { $problems += "nuspec version is not $version" }
        $groups = @{}
        foreach ($g in $nuspec.SelectNodes('//n:dependencies/n:group', $ns)) {
            $deps = @{}
            foreach ($d in $g.SelectNodes('n:dependency', $ns)) { $deps[$d.id] = $d.version }
            $groups[$g.targetFramework] = $deps
        }
        foreach ($tfm in $ExpectedUmbracoRanges.Keys) {
            if (-not $groups.ContainsKey($tfm)) { $problems += "no dependency group for $tfm"; continue }
            $actual = $groups[$tfm]['Umbraco.Cms']
            if ($actual -ne $ExpectedUmbracoRanges[$tfm]) { $problems += "$tfm Umbraco.Cms range is '$actual', expected '$($ExpectedUmbracoRanges[$tfm])'" }
        }

        $manifestEntry = $zip.Entries | Where-Object { $_.FullName -eq 'staticwebassets/App_Plugins/Kraftvaerk.Umbraco.Headless.BlockPreview/umbraco-package.json' }
        if ($manifestEntry) {
            $reader = New-Object System.IO.StreamReader($manifestEntry.Open())
            $manifest = $reader.ReadToEnd() | ConvertFrom-Json; $reader.Close()
            if ($manifest.version -ne $version) { $problems += "umbraco-package.json version is '$($manifest.version)', expected '$version'" }
            $js = $manifest.extensions[0].js
            if ($js -ne '/App_Plugins/Kraftvaerk.Umbraco.Headless.BlockPreview/dist.js') { $problems += "umbraco-package.json entry point is '$js'" }
        }

        if ($problems.Count -gt 0) { throw "Package validation failed:`n  - $($problems -join "`n  - ")" }

        $groupText = ($groups.Keys | Sort-Object | ForEach-Object {
            $t = $_; "$t -> " + (($groups[$t].Keys | Sort-Object | ForEach-Object { "$_ $($groups[$t][$_])" }) -join ', ')
        })
        $script:PackInfo = [pscustomobject]@{ Path = $nupkg; Version = $version; Groups = $groupText; Files = $entries.Count }
        Write-Host "    OK: $nupkg"
        $groupText | ForEach-Object { Write-Host "    $_" }
    }
    finally { $zip.Dispose() }
}

function Clear-LocalPackageCache([string] $version) {
    # The nupkg is rebuilt with the same version; drop the copy NuGet cached from an earlier pack.
    $line = (& dotnet nuget locals global-packages --list) | Select-Object -First 1
    $globalPackages = ($line -replace '^\s*global-packages:\s*', '').Trim()
    if ($globalPackages) {
        $cached = Join-Path $globalPackages ("{0}\{1}" -f $PackageId.ToLowerInvariant(), $version.ToLowerInvariant())
        if (Test-Path $cached) { Remove-Item $cached -Recurse -Force }
    }
}

function Build-Site([int] $v, [bool] $useLocalPackage) {
    $siteDir = Get-SiteDir $v
    $props = @("-p:UseLocalPackage=$($useLocalPackage.ToString().ToLowerInvariant())")
    if ($useLocalPackage) {
        $version = Get-PackageVersion
        if (-not (Test-Path (Join-Path $NupkgDir "$PackageId.$version.nupkg"))) { Invoke-Pack }
        Clear-LocalPackageCache $version
        Invoke-Native "restore site v$v (nupkg)" { dotnet restore $siteDir @props --force }
        Invoke-Native "build site v$v (nupkg)" { dotnet build $siteDir -c $Configuration @props --no-restore }
    }
    else {
        Invoke-Native "build site v$v" { dotnet build $siteDir -c $Configuration @props }
    }
}

function Start-Frontend([int] $v) {
    $s = $Sites["$v"]
    if (Test-PortListening $s.Frontend) { throw "Port $($s.Frontend) is already in use; stop whatever listens there (an earlier run?) and retry." }
    if (-not (Test-Path (Join-Path $FrontendDir 'node_modules'))) { Install-NpmDependencies $FrontendDir | Out-Null }
    $node = (Get-Command node).Source
    $p = Start-Background -FilePath $node -Arguments @('server.js') -WorkingDirectory $FrontendDir `
        -Environment @{ PORT = "$($s.Frontend)" } -LogName "frontend-v$v"
    # Not ready = not returned to the caller, so stop it here or it is orphaned.
    try { Wait-HttpReady "http://localhost:$($s.Frontend)/" $p 30 (Join-Path $LogDir "frontend-v$v.log") | Out-Null }
    catch { Stop-Background $p "frontend-v$v"; throw }
    return $p
}

function Start-Site([int] $v, [bool] $useLocalPackage) {
    $s = $Sites["$v"]
    foreach ($port in @($s.Https, $s.Http)) {
        if (Test-PortListening $port) { throw "Port $port is already in use; stop whatever listens there (an earlier run?) and retry." }
    }
    $siteDir = Get-SiteDir $v
    $bin = if ($useLocalPackage) { 'bin.package' } else { 'bin' }
    $dll = Join-Path $siteDir "$bin\$Configuration\$($s.Tfm)\BlockPreview.Site.V$v.dll"
    if (-not (Test-Path $dll)) { throw "Site v$v is not built: $dll" }
    $p = Start-Background -FilePath 'dotnet' -Arguments @("`"$dll`"") -WorkingDirectory $siteDir -LogName "site-v$v" -Environment @{
        ASPNETCORE_ENVIRONMENT = 'Development'
        ASPNETCORE_URLS        = "https://localhost:$($s.Https);http://localhost:$($s.Http)"
    }
    # First boot = unattended install + uSync import; give it time. Not ready = stop it here (see Start-Frontend).
    try { Wait-HttpReady "http://localhost:$($s.Http)/umbraco" $p 300 (Join-Path $LogDir "site-v$v.log") | Out-Null }
    catch { Stop-Background $p "site-v$v"; throw }
    return $p
}

function Invoke-Run {
    $requested = @(Resolve-Versions $Umbraco)
    if (-not $Umbraco -or $requested.Count -ne 1) { throw 'run needs exactly one version: ./build.ps1 run -Umbraco 17|18|19 [-Package]' }
    $v = $requested[0]
    $s = $Sites["$v"]
    Assert-Npm
    Build-Site $v $Package.IsPresent
    $frontend = Start-Frontend $v
    try {
        Write-Step "run: Umbraco $v at https://localhost:$($s.Https)/umbraco (admin@example.com / 1234567890), frontend http://localhost:$($s.Frontend). Ctrl+C to stop."
        $props = @("-p:UseLocalPackage=$($Package.IsPresent.ToString().ToLowerInvariant())")
        & dotnet run --project (Get-SiteDir $v) -c $Configuration --no-build @props --launch-profile "BlockPreview.Site.V$v"
    }
    finally { Stop-Background $frontend "frontend-v$v" }
}

$script:E2eResults = @()

function Invoke-E2e([int[]] $versions, [bool] $useLocalPackage) {
    Assert-Npm
    Write-Step "e2e: Umbraco $($versions -join ', ') against $(if ($useLocalPackage) { 'the packed nupkg' } else { 'the project reference' })"
    Install-NpmDependencies $E2eDir
    if (-not (Test-Path (Join-Path $FrontendDir 'node_modules'))) { Install-NpmDependencies $FrontendDir }
    Push-Location $E2eDir
    try { Invoke-Native 'playwright install chromium' { npx playwright install chromium } }
    finally { Pop-Location }

    $failed = @()
    foreach ($v in $versions) {
        $s = $Sites["$v"]
        Write-Host ''
        Write-Host "--- e2e v$v (Umbraco $($s.Umbraco), https://localhost:$($s.Https))" -ForegroundColor Yellow
        $result = [pscustomobject]@{ Version = $v; Umbraco = $s.Umbraco; Passed = 0; Failed = 0; Skipped = 0; Flaky = 0; Status = 'not run'; Note = '' }
        $frontend = $null; $site = $null
        try {
            Build-Site $v $useLocalPackage
            $frontend = Start-Frontend $v
            $site = Start-Site $v $useLocalPackage

            $saved = @{}
            $envs = @{
                UMBRACO_URL = "https://localhost:$($s.Https)"; FRONTEND_URL = "http://localhost:$($s.Frontend)"; UMBRACO_VERSION = "$v"
            }
            foreach ($k in $envs.Keys) { $saved[$k] = [Environment]::GetEnvironmentVariable($k); [Environment]::SetEnvironmentVariable($k, $envs[$k]) }
            Push-Location $E2eDir
            try { & npx playwright test; $code = $LASTEXITCODE }
            finally {
                Pop-Location
                foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }
            }

            $json = Join-Path $E2eDir "test-results\v$v\results.json"
            if (Test-Path $json) {
                $stats = (Get-Content $json -Raw | ConvertFrom-Json).stats
                $result.Passed = [int]$stats.expected; $result.Failed = [int]$stats.unexpected
                $result.Skipped = [int]$stats.skipped; $result.Flaky = [int]$stats.flaky
            }
            $result.Status = if ($code -eq 0) { 'passed' } else { 'FAILED' }
            if ($code -ne 0) { $result.Note = "see tests/e2e/playwright-report/v$v" }
        }
        catch {
            $result.Status = 'FAILED'
            $result.Note = $_.Exception.Message
            Write-Host "    $($_.Exception.Message)" -ForegroundColor Red
        }
        finally {
            Stop-Background $site "site-v$v"
            Stop-Background $frontend "frontend-v$v"
        }
        $script:E2eResults += $result
        if ($result.Status -ne 'passed') { $failed += "v$v" }
    }
    $script:E2eResults | Format-Table -AutoSize | Out-String | Write-Host
    if ($failed.Count -gt 0) { throw "e2e failed for: $($failed -join ', ')" }
}

function Invoke-CleanSites {
    Write-Step 'clean-sites: deleting site databases'
    foreach ($v in $Versions) {
        $data = Join-Path (Get-SiteDir $v) 'umbraco\Data'
        if (Test-Path $data) {
            Remove-Item $data -Recurse -Force
            Write-Host "    removed $data"
        }
    }
}

function Write-VerifySummary([System.Collections.Specialized.OrderedDictionary] $steps, [bool] $ok) {
    New-Item -ItemType Directory -Force $Artifacts | Out-Null
    $lines = @()
    $lines += "# verify: $PackageId $(Get-PackageVersion)"
    $lines += ''
    $lines += "Result: **$(if ($ok) { 'PASSED' } else { 'FAILED' })** ($(Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))"
    $lines += ''
    $lines += '| Step | Result |'
    $lines += '|------|--------|'
    foreach ($k in $steps.Keys) { $lines += "| $k | $($steps[$k]) |" }
    $lines += ''
    $lines += '## Per Umbraco version'
    $lines += ''
    $lines += '| Umbraco | TFM | Unit tests (passed/total) | E2E (passed/failed/skipped) | E2E status |'
    $lines += '|---------|-----|---------------------------|-----------------------------|------------|'
    foreach ($v in $Versions) {
        $u = $script:UnitResults | Where-Object { $_.Leg -eq "v$v" } | Select-Object -First 1
        $e = $script:E2eResults | Where-Object { $_.Version -eq $v } | Select-Object -First 1
        $unit = if ($u) { "$($u.Passed)/$($u.Total)$(if ($u.Failed) { " ($($u.Failed) failed)" })" } else { 'not run' }
        $e2e = if ($e) { "$($e.Passed)/$($e.Failed)/$($e.Skipped)" } else { 'not run' }
        $status = if ($e) { "$($e.Status)$(if ($e.Note) { " - $($e.Note)" })" } else { 'not run' }
        $lines += "| $($Sites["$v"].Umbraco) | $($Sites["$v"].Tfm) | $unit | $e2e | $status |"
    }
    if ($script:PackInfo) {
        $lines += ''
        $lines += '## Package'
        $lines += ''
        $lines += "- ``$($script:PackInfo.Path)``"
        foreach ($g in $script:PackInfo.Groups) { $lines += "- $g" }
    }
    $path = Join-Path $Artifacts 'verify-summary.md'
    Set-Content -Path $path -Value $lines -Encoding UTF8
    Write-Host ''
    Write-Host "Summary written to $path"
    $lines | ForEach-Object { Write-Host $_ }
}

function Invoke-Verify {
    $steps = [ordered]@{ 'clean-sites' = 'not run'; build = 'not run'; test = 'not run'; pack = 'not run'; e2e = 'not run' }
    $ok = $true
    try {
        Invoke-CleanSites; $steps['clean-sites'] = 'passed'
        Invoke-Build; $steps.build = 'passed'
        try { Invoke-Test; $steps.test = 'passed' } catch { $steps.test = "FAILED: $($_.Exception.Message)"; $ok = $false }
        Invoke-Pack; $steps.pack = 'passed'
        try { Invoke-E2e $Versions $true; $steps.e2e = 'passed' } catch { $steps.e2e = "FAILED: $($_.Exception.Message)"; $ok = $false }
    }
    catch {
        $ok = $false
        $failedStep = $steps.Keys | Where-Object { $steps[$_] -eq 'not run' } | Select-Object -First 1
        if ($failedStep) { $steps[$failedStep] = "FAILED: $($_.Exception.Message)" }
    }
    Write-VerifySummary $steps $ok
    if (-not $ok) { throw 'verify failed.' }
}

# ---------------------------------------------------------------------------------------------- main

Push-Location $Root
try {
    switch ($Command) {
        'build' { Invoke-Build }
        'test' { Invoke-Test }
        'pack' { Invoke-Pack }
        'run' { Invoke-Run }
        'e2e' { Invoke-E2e (Resolve-Versions $Umbraco) (-not $ProjectReference.IsPresent) }
        'verify' { Invoke-Verify }
        'clean-sites' { Invoke-CleanSites }
    }
    Write-Host ''
    Write-Host "${Command}: OK" -ForegroundColor Green
    exit 0
}
catch {
    Write-Host ''
    Write-Host "${Command}: FAILED - $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
finally {
    Pop-Location
}
