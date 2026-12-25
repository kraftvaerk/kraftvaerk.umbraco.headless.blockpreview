<#
.SYNOPSIS
  Build, test, pack and verify a Kraftvaerk Umbraco package against Umbraco 17, 18 and 19.

.DESCRIPTION
  This script is identical in every Kraftvaerk Umbraco package repository. Do not change it in a package repo:
  change kraftvaerk-umbraco/shared/files/build.ps1 and run sync-shared.ps1, so all packages keep working the same way.

  Repo-specific input:
    repo.props              package id, version, package project, assembly name (MSBuild, also used by the sites)
    build.config.psd1       test project, extension, example frontend, sites + ports, readiness check, nupkg contents
    Directory.Build.props   Umbraco versions: floor, 17, 18, 19 (shared, identical in every repo)

  Commands:
    ./build.ps1 build                          npm ci + build the backoffice extension (if any), dotnet build -c Release
    ./build.ps1 test                           unit tests: net10.0 @ floor (17.5.3), 17, 18 and net11.0 @ 19
    ./build.ps1 pack                           dotnet pack -> artifacts/nupkg, then validate the nupkg
    ./build.ps1 run -Umbraco 19 [-Package]     run one site (+ the example frontend, if any) in the foreground.
                                               Default: project reference to src/. -Package: the packed nupkg.
    ./build.ps1 e2e [-Umbraco 17,18,19] [-ProjectReference]
                                               per version: build + start the site (+ frontend), run Playwright, stop.
                                               Default: all versions against the packed nupkg (packs if missing).
    ./build.ps1 verify [-ProjectReference]     clean-sites -> build -> test -> pack -> e2e on 17, 18 and 19.
                                               Writes artifacts/verify-summary.md; exit code 0 only if everything passed.
    ./build.ps1 clean-sites                    delete the site databases so the next run reinstalls and re-imports uSync

  Works on Windows PowerShell 5.1 and PowerShell 7. Needs the .NET SDK from global.json and Node.js + npm on PATH
  (backoffice extension, example frontend, Playwright).
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet('build', 'test', 'pack', 'run', 'e2e', 'verify', 'clean-sites')]
    [string] $Command = 'build',

    # 17, 18 and/or 19. "17,18" as a single string works too (powershell -File passes lists that way).
    [string[]] $Umbraco,

    # run: use the packed nupkg instead of the project reference.
    [switch] $Package,

    # e2e / verify: use the project reference instead of the packed nupkg.
    [switch] $ProjectReference,

    [string] $Configuration = 'Release'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$Root = $PSScriptRoot
$Artifacts = Join-Path $Root 'artifacts'
$NupkgDir = Join-Path $Artifacts 'nupkg'
$LogDir = Join-Path $Artifacts 'logs'
$E2EDir = Join-Path $Root 'tests/e2e'
$OnWindows = ($PSVersionTable.PSEdition -eq 'Desktop') -or [bool](Get-Variable -Name IsWindows -ValueOnly -ErrorAction SilentlyContinue)

# Every process this script starts; whatever is still running when the script ends is stopped (and only those).
$script:Started = New-Object System.Collections.Generic.List[System.Diagnostics.Process]

# ---------------------------------------------------------------------------------------------------------------------
# configuration
# ---------------------------------------------------------------------------------------------------------------------

function Read-MSBuildProperties([string[]] $Files) {
    # Unconditional <PropertyGroup> values of the given files, with $(Name) references between them expanded.
    $props = @{}
    foreach ($file in $Files) {
        [xml] $xml = Get-Content $file -Raw
        foreach ($node in $xml.SelectNodes("//*[local-name()='PropertyGroup' and not(@Condition)]/*[not(@Condition)]")) {
            $props[$node.LocalName] = $node.InnerText.Trim()
        }
    }
    for ($pass = 0; $pass -lt 5; $pass++) {
        foreach ($key in @($props.Keys)) {
            $value = $props[$key]
            foreach ($m in [regex]::Matches($value, '\$\(([A-Za-z0-9_]+)\)')) {
                $name = $m.Groups[1].Value
                if ($props.ContainsKey($name)) { $value = $value.Replace($m.Value, $props[$name]) }
            }
            $props[$key] = $value
        }
    }
    return $props
}

$Msb = Read-MSBuildProperties @((Join-Path $Root 'Directory.Build.props'), (Join-Path $Root 'repo.props'))
foreach ($name in @('VersionPrefix', 'KraftvaerkPackageId', 'KraftvaerkPackageProject', 'KraftvaerkPackageAssembly',
        'UmbracoFloorVersion', 'Umbraco17Version', 'Umbraco18Version', 'Umbraco19Version', 'UmbracoNet10Range', 'UmbracoNet11Range')) {
    if (-not $Msb.ContainsKey($name) -or -not $Msb[$name]) { throw "MSBuild property '$name' not found in Directory.Build.props / repo.props." }
}
$Config = Import-PowerShellDataFile (Join-Path $Root 'build.config.psd1')

$PackageId = $Msb['KraftvaerkPackageId']
$PackageVersion = $Msb['VersionPrefix']
if ($Msb.ContainsKey('VersionSuffix') -and $Msb['VersionSuffix']) { $PackageVersion = "$PackageVersion-$($Msb['VersionSuffix'])" }
$PackageProject = Join-Path $Root $Msb['KraftvaerkPackageProject']
$PackageAssembly = $Msb['KraftvaerkPackageAssembly']
$TestProject = Join-Path $Root $Config.TestProject

# Umbraco 17 and 18 run on .NET 10, Umbraco 19 on .NET 11.
$Tfm = @{ '17' = 'net10.0'; '18' = 'net10.0'; '19' = 'net11.0' }
$SiteVersions = @('17', '18', '19')
foreach ($v in $SiteVersions) { if (-not $Config.Sites.ContainsKey($v)) { throw "build.config.psd1: Sites has no entry for '$v'." } }

# Unit test legs. The floor leg runs the tests on the lowest Umbraco the package allows on net10.0.
$UnitLegs = @(
    [pscustomobject]@{ Key = 'floor'; Tfm = 'net10.0'; Cms = $Msb['UmbracoFloorVersion']; Label = "$($Msb['UmbracoFloorVersion']) (floor)" }
    [pscustomobject]@{ Key = '17'; Tfm = 'net10.0'; Cms = $Msb['Umbraco17Version']; Label = $Msb['Umbraco17Version'] }
    [pscustomobject]@{ Key = '18'; Tfm = 'net10.0'; Cms = $Msb['Umbraco18Version']; Label = $Msb['Umbraco18Version'] }
    [pscustomobject]@{ Key = '19'; Tfm = 'net11.0'; Cms = $Msb['Umbraco19Version']; Label = $Msb['Umbraco19Version'] }
)
$ExpectedRanges = [ordered]@{ 'net10.0' = $Msb['UmbracoNet10Range']; 'net11.0' = $Msb['UmbracoNet11Range'] }

function Get-ConfigValue($Table, [string] $Key, $Default = $null) {
    if ($null -ne $Table -and $Table.ContainsKey($Key) -and $null -ne $Table[$Key]) { return $Table[$Key] }
    return $Default
}

# ---------------------------------------------------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------------------------------------------------

function Write-Step([string] $Message) { Write-Host ''; Write-Host "==> $Message" -ForegroundColor Cyan }

function Invoke-Native {
    # Runs a tool and throws if it fails. Its output goes to the host, never into the caller's return value.
    param([Parameter(Mandatory)] [string] $FilePath, [string[]] $Arguments = @(), [string] $WorkingDirectory = $Root)
    Write-Host "> $FilePath $($Arguments -join ' ')" -ForegroundColor DarkGray
    Push-Location $WorkingDirectory
    # Windows PowerShell turns redirected native stderr into error records (terminating under 'Stop'); only the exit
    # code decides success.
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & $FilePath @Arguments 2>&1 | ForEach-Object { "$_" } | Out-Host
        $exitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previous
        Pop-Location
    }
    if ($exitCode -ne 0) { throw "'$FilePath $($Arguments -join ' ')' failed with exit code $exitCode" }
}

function Assert-Npm {
    if (-not (Get-Command npm -ErrorAction SilentlyContinue) -or -not (Get-Command node -ErrorAction SilentlyContinue)) {
        throw 'node/npm not found on PATH. Install Node.js 20 or newer, or activate it in this shell (fnm, nvm, ...).'
    }
}

function Initialize-NodeProject([string] $Directory, [switch] $Force) {
    # npm ci when node_modules is missing or older than package-lock.json (always with -Force).
    Assert-Npm
    $marker = Join-Path $Directory 'node_modules/.package-lock.json'
    $lock = Join-Path $Directory 'package-lock.json'
    $stale = (-not (Test-Path $marker)) -or ((Test-Path $lock) -and (Get-Item $lock).LastWriteTimeUtc -gt (Get-Item $marker).LastWriteTimeUtc)
    if ($Force -or $stale) { Invoke-Native npm @('ci', '--no-audit', '--no-fund') $Directory }
}

function Resolve-Versions([string[]] $Requested) {
    $list = @($Requested | ForEach-Object { "$_" -split '[,; ]+' } | Where-Object { $_ })
    if ($list.Count -eq 0) { return $SiteVersions }
    foreach ($v in $list) { if ($SiteVersions -notcontains $v) { throw "Unknown Umbraco version '$v'. Use 17, 18 or 19." } }
    return $list
}

function Get-Site([string] $Version) {
    $site = $Config.Sites[$Version]
    $project = Join-Path $Root $site.Project
    return [pscustomobject]@{
        Version  = $Version
        Tfm      = $Tfm[$Version]
        Project  = $project
        Dir      = Split-Path $project -Parent
        Name     = [IO.Path]::GetFileNameWithoutExtension($project)
        Https    = [int] $site.Https
        Http     = [int] $site.Http
        Frontend = [int] (Get-ConfigValue $site 'Frontend' 0)
    }
}

function Get-SiteDll($Site, [bool] $UsePackage) {
    $bin = if ($UsePackage) { 'bin/package' } else { 'bin' }
    return Join-Path $Site.Dir "$bin/$Configuration/$($Site.Tfm)/$($Site.Name).dll"
}

function Get-NupkgPath { Join-Path $NupkgDir "$PackageId.$PackageVersion.nupkg" }

function Test-PortInUse([int] $Port) {
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $async = $client.BeginConnect('127.0.0.1', $Port, $null, $null)
        if ($async.AsyncWaitHandle.WaitOne(500)) { $client.EndConnect($async); return $true }
        return $false
    }
    catch { return $false }
    finally { $client.Close() }
}

function Assert-PortsFree([int[]] $Ports, [string] $What) {
    foreach ($port in $Ports) {
        if ($port -and (Test-PortInUse $port)) { throw "Port $port ($What) is already in use. Stop whatever listens there (an earlier run?) and retry." }
    }
}

function Wait-Ready {
    param([string] $Url, [hashtable] $Headers = @{}, [string] $Match, [int] $TimeoutSeconds, [System.Diagnostics.Process] $Process, [string] $Name)
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        if ($Process.HasExited) { throw "$Name exited with code $($Process.ExitCode) before it became ready. See artifacts/logs/$Name.*.log" }
        try {
            $response = Invoke-WebRequest -Uri $Url -Headers $Headers -UseBasicParsing -TimeoutSec 10
            if ($response.StatusCode -eq 200 -and (-not $Match -or "$($response.Content)" -match $Match)) { return }
        }
        catch { }
        Start-Sleep -Seconds 2
    }
    throw "$Name did not answer $Url within $TimeoutSeconds s. See artifacts/logs/$Name.*.log"
}

function Start-Logged {
    # Starts a background process with its output in artifacts/logs/<Name>.out|err.log. Returns only the Process.
    param([string] $FilePath, [string[]] $Arguments, [string] $WorkingDirectory, [hashtable] $Environment, [string] $Name)
    New-Item -ItemType Directory -Force $LogDir | Out-Null
    $saved = @{}
    foreach ($key in $Environment.Keys) {
        $saved[$key] = [Environment]::GetEnvironmentVariable($key, 'Process')
        [Environment]::SetEnvironmentVariable($key, $Environment[$key], 'Process')
    }
    try {
        $process = Start-Process -FilePath $FilePath -ArgumentList $Arguments -WorkingDirectory $WorkingDirectory -PassThru -NoNewWindow `
            -RedirectStandardOutput (Join-Path $LogDir "$Name.out.log") -RedirectStandardError (Join-Path $LogDir "$Name.err.log")
    }
    finally {
        foreach ($key in $saved.Keys) { [Environment]::SetEnvironmentVariable($key, $saved[$key], 'Process') }
    }
    $null = $process.Handle   # keeps ExitCode readable after the process ends (Windows PowerShell)
    $script:Started.Add($process)
    Write-Host "    started $Name (pid $($process.Id)), logs: artifacts/logs/$Name.*.log" -ForegroundColor DarkGray
    return $process
}

function Stop-Tree([System.Diagnostics.Process] $Process, [string] $Name) {
    # Stops a process this script started, with its children. Never anything else, never by name.
    if ($null -eq $Process) { return }
    $ErrorActionPreference = 'Continue'
    try {
        if (-not $Process.HasExited) {
            Write-Host "    stopping $Name (pid $($Process.Id))" -ForegroundColor DarkGray
            if ($OnWindows) { & taskkill.exe /PID $Process.Id /T /F 2>&1 | Out-Null }
            else { $Process.Kill($true) }
            $null = $Process.WaitForExit(15000)
        }
    }
    catch { Write-Warning "Could not stop $Name (pid $($Process.Id)): $_" }
    finally { $null = $script:Started.Remove($Process) }
}

function Get-LocalPackageFolder($Site) {
    # Where package mode extracts the packed nupkg: its own packages folder, never the global NuGet cache.
    $folder = "$(& dotnet msbuild $Site.Project -getProperty:RestorePackagesPath -p:UseLocalPackage=true)".Trim()
    if ($LASTEXITCODE -ne 0 -or -not $folder) { throw "RestorePackagesPath is not set for $($Site.Project) (sites/Directory.Build.props)." }
    return Join-Path $folder "$($PackageId.ToLowerInvariant())/$($PackageVersion.ToLowerInvariant())"
}

function Clear-LocalPackage([string] $Folder) {
    # The version does not change between packs, so drop the copy NuGet extracted from an earlier pack.
    if (Test-Path $Folder) { Write-Host "    removing $Folder" -ForegroundColor DarkGray; Remove-Item $Folder -Recurse -Force }
}

function Assert-LocalPackage([string] $Folder) {
    # The same version may be published on nuget.org: make sure the site got the nupkg that was just packed.
    $stream = [System.IO.File]::OpenRead((Get-NupkgPath))
    $sha = [System.Security.Cryptography.SHA512]::Create()
    try { $expected = [Convert]::ToBase64String($sha.ComputeHash($stream)) } finally { $stream.Dispose(); $sha.Dispose() }
    $metadata = Get-Content (Join-Path $Folder '.nupkg.metadata') -Raw | ConvertFrom-Json
    if ($metadata.contentHash -ne $expected) { throw "The site restored $PackageId $PackageVersion from $($metadata.source), not the packed $(Get-NupkgPath)." }
    Write-Host "    restored the packed nupkg (sha512 matches)" -ForegroundColor DarkGray
}

function Build-Site($Site, [bool] $UsePackage) {
    Write-Step "Build site v$($Site.Version) ($(if ($UsePackage) { "packed nupkg $PackageVersion" } else { 'project reference' }))"
    if ($UsePackage) {
        if (-not (Test-Path (Get-NupkgPath))) {
            Write-Host "    $(Get-NupkgPath) not found, packing first"
            $checks = Invoke-Pack
            if (@($checks | Where-Object { -not $_.Ok }).Count -gt 0) { throw 'nupkg validation failed' }
        }
        $folder = Get-LocalPackageFolder $Site
        Clear-LocalPackage $folder
        Invoke-Native dotnet @('restore', $Site.Project, '--force', '-p:UseLocalPackage=true')
        Assert-LocalPackage $folder
        Invoke-Native dotnet @('build', $Site.Project, '-c', $Configuration, '--no-restore', '-nologo', '-p:UseLocalPackage=true')
    }
    else {
        Invoke-Native dotnet @('build', $Site.Project, '-c', $Configuration, '-nologo')
    }
}

function Get-SiteEnvironment($Site) {
    return @{
        ASPNETCORE_ENVIRONMENT = 'Development'
        ASPNETCORE_URLS        = "https://localhost:$($Site.Https);http://localhost:$($Site.Http)"
    }
}

function Start-Site($Site, [bool] $UsePackage) {
    Assert-PortsFree @($Site.Https, $Site.Http) "Umbraco $($Site.Version) site"
    $dll = Get-SiteDll $Site $UsePackage
    if (-not (Test-Path $dll)) { throw "Site v$($Site.Version) is not built: $dll" }
    Write-Step "Start Umbraco $($Site.Version) on https://localhost:$($Site.Https)"
    $name = "site-v$($Site.Version)"
    $process = Start-Logged -FilePath 'dotnet' -Arguments @("`"$dll`"") -WorkingDirectory $Site.Dir -Environment (Get-SiteEnvironment $Site) -Name $name
    # Ready = installed and seeded: first boot runs the unattended install and the uSync import.
    $ready = $Config.SiteReady
    try {
        Wait-Ready -Url "http://localhost:$($Site.Http)$($ready.Path)" -Headers (Get-ConfigValue $ready 'Headers' @{}) `
            -Match (Get-ConfigValue $ready 'Match' '') -TimeoutSeconds 420 -Process $process -Name $name
    }
    catch { Stop-Tree $process $name; throw }
    return $process
}

function Expand-Placeholders([string] $Text, $Site) {
    return $Text.Replace('{Https}', "$($Site.Https)").Replace('{Http}', "$($Site.Http)").Replace('{Frontend}', "$($Site.Frontend)")
}

function Start-Frontend($Site) {
    $frontend = $Config.Frontend
    $dir = Join-Path $Root $frontend.Dir
    Initialize-NodeProject $dir
    Assert-PortsFree @($Site.Frontend) "example frontend for Umbraco $($Site.Version)"
    Write-Step "Start example frontend on http://localhost:$($Site.Frontend)"
    $environment = @{}
    $frontendEnv = Get-ConfigValue $frontend 'Env' @{}
    foreach ($key in $frontendEnv.Keys) { $environment[$key] = Expand-Placeholders $frontendEnv[$key] $Site }
    $name = "frontend-v$($Site.Version)"
    $process = Start-Logged -FilePath (Get-Command node).Source -Arguments @($frontend.NodeArguments) -WorkingDirectory $dir -Environment $environment -Name $name
    try { Wait-Ready -Url "http://localhost:$($Site.Frontend)$($frontend.ReadyPath)" -TimeoutSeconds 90 -Process $process -Name $name }
    catch { Stop-Tree $process $name; throw }
    return $process
}

function Get-TrxCounts([string] $Path) {
    [xml] $trx = Get-Content $Path -Raw
    $c = $trx.TestRun.ResultSummary.Counters
    $n = { param($attr) [int] ('0' + $c.GetAttribute($attr)) }
    return @{ Total = (& $n 'total'); Passed = (& $n 'passed'); Failed = (& $n 'failed') + (& $n 'error') + (& $n 'timeout'); Skipped = (& $n 'notExecuted') }
}

# ---------------------------------------------------------------------------------------------------------------------
# commands
# ---------------------------------------------------------------------------------------------------------------------

function Invoke-Build {
    $extension = Get-ConfigValue $Config 'Extension'
    if ($extension) {
        Write-Step "Backoffice extension: npm ci + npm run $($extension.BuildScript)"
        $dir = Join-Path $Root $extension.Dir
        Initialize-NodeProject $dir -Force
        Invoke-Native npm @('run', $extension.BuildScript) $dir
    }
    Write-Step "dotnet build $PackageId $PackageVersion ($Configuration, net10.0 + net11.0)"
    Invoke-Native dotnet @('build', $PackageProject, '-c', $Configuration, '-nologo')
    Write-Step "dotnet build tests ($Configuration)"
    Invoke-Native dotnet @('build', $TestProject, '-c', $Configuration, '-nologo')
}

function Invoke-Test {
    $resultsDir = Join-Path $Artifacts 'test-results'
    $results = New-Object System.Collections.Generic.List[object]
    foreach ($leg in $UnitLegs) {
        Write-Step "Unit tests: $($leg.Tfm) @ Umbraco $($leg.Label)"
        $trx = "unit-$($leg.Key).trx"
        $trxPath = Join-Path $resultsDir $trx
        if (Test-Path $trxPath) { Remove-Item $trxPath -Force }
        $ok = $true
        try {
            Invoke-Native dotnet @('test', $TestProject, '-c', $Configuration, '-f', $leg.Tfm, "-p:UmbracoCmsVersion=$($leg.Cms)", '-nologo',
                '--logger', "trx;LogFileName=$trx", '--results-directory', $resultsDir)
        }
        catch { $ok = $false; Write-Host "    $_" -ForegroundColor Red }
        $counts = if (Test-Path $trxPath) { Get-TrxCounts $trxPath } else { @{ Total = 0; Passed = 0; Failed = 0; Skipped = 0 } }
        $results.Add([pscustomobject]@{
                Key = $leg.Key; Label = $leg.Label; Tfm = $leg.Tfm
                Ok = ($ok -and $counts.Failed -eq 0 -and $counts.Total -gt 0)
                Passed = $counts.Passed; Failed = $counts.Failed; Total = $counts.Total
            })
    }
    return , $results.ToArray()
}

function Invoke-Pack {
    Write-Step "Pack $PackageId $PackageVersion -> artifacts/nupkg"
    New-Item -ItemType Directory -Force $NupkgDir | Out-Null
    Get-ChildItem $NupkgDir -Filter "$PackageId.*" -ErrorAction SilentlyContinue | Remove-Item -Force
    Invoke-Native dotnet @('pack', $PackageProject, '-c', $Configuration, '-o', $NupkgDir, '-nologo')
    return , (Test-Nupkg)
}

function Read-ZipText($Zip, [string] $EntryName) {
    $entry = $Zip.Entries | Where-Object { $_.FullName -eq $EntryName } | Select-Object -First 1
    if (-not $entry) { return $null }
    $reader = New-Object System.IO.StreamReader($entry.Open())
    try { return $reader.ReadToEnd() } finally { $reader.Dispose() }
}

function Test-Nupkg {
    Write-Step 'Validate the nupkg'
    $nupkg = Get-NupkgPath
    $checks = New-Object System.Collections.Generic.List[object]
    $add = { param([string] $Name, [bool] $Ok, [string] $Detail = '') $checks.Add([pscustomobject]@{ Name = $Name; Ok = $Ok; Detail = $Detail }) }

    & $add "$PackageId.$PackageVersion.nupkg exists" (Test-Path $nupkg)
    if (Test-Path $nupkg) {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $zip = [System.IO.Compression.ZipFile]::OpenRead($nupkg)
        try {
            $entries = @($zip.Entries | ForEach-Object { $_.FullName })
            foreach ($tfm in $ExpectedRanges.Keys) {
                & $add "lib/$tfm/$PackageAssembly.dll" ($entries -contains "lib/$tfm/$PackageAssembly.dll")
            }

            $nuspecName = ($entries | Where-Object { $_ -like '*.nuspec' } | Select-Object -First 1)
            [xml] $nuspec = Read-ZipText $zip $nuspecName
            $ns = New-Object System.Xml.XmlNamespaceManager($nuspec.NameTable)
            $ns.AddNamespace('n', $nuspec.DocumentElement.NamespaceURI)
            $meta = { param($name) $node = $nuspec.SelectSingleNode("//n:metadata/n:$name", $ns); if ($node) { $node.InnerText } else { '' } }

            $version = & $meta 'version'
            & $add "nuspec version $PackageVersion" ($version -eq $PackageVersion) "found $version"
            $readme = & $meta 'readme'
            & $add "readme ($readme)" ($readme -and $entries -contains $readme)
            $icon = & $meta 'icon'
            & $add "icon ($icon)" ($icon -and $entries -contains $icon)

            $dependency = $Config.UmbracoDependency
            foreach ($tfm in $ExpectedRanges.Keys) {
                $group = $nuspec.SelectNodes('//n:dependencies/n:group', $ns) | Where-Object { $_.GetAttribute('targetFramework') -eq $tfm } | Select-Object -First 1
                $dep = if ($group) { $group.SelectSingleNode("n:dependency[@id='$dependency']", $ns) } else { $null }
                $range = if ($dep) { $dep.GetAttribute('version') } else { '<missing>' }
                & $add "$tfm depends on $dependency $($ExpectedRanges[$tfm])" ($range -eq $ExpectedRanges[$tfm]) "found $range"
            }

            foreach ($pattern in @(Get-ConfigValue $Config 'NupkgFiles' @())) {
                & $add "contains $pattern" (@($entries | Where-Object { $_ -like $pattern }).Count -gt 0)
            }
            foreach ($pattern in @(Get-ConfigValue $Config 'NupkgForbidden' @())) {
                $found = @($entries | Where-Object { $_ -like $pattern })
                & $add "does not contain $pattern" ($found.Count -eq 0) ($found -join ', ')
            }

            $manifestEntry = Get-ConfigValue $Config 'UmbracoPackageManifest'
            if ($manifestEntry) {
                $manifestText = Read-ZipText $zip $manifestEntry
                $manifestVersion = if ($manifestText) { ($manifestText | ConvertFrom-Json).version } else { '<missing>' }
                & $add "$manifestEntry version $PackageVersion" ($manifestVersion -eq $PackageVersion) "found $manifestVersion"
            }
        }
        finally { $zip.Dispose() }
    }

    foreach ($check in $checks) {
        $mark = if ($check.Ok) { 'OK  ' } else { 'FAIL' }
        Write-Host "  [$mark] $($check.Name) $(if (-not $check.Ok) { $check.Detail })" -ForegroundColor $(if ($check.Ok) { 'Green' } else { 'Red' })
    }
    return , $checks.ToArray()
}

function Invoke-E2E([string[]] $Versions, [bool] $UsePackage) {
    $mode = if ($UsePackage) { 'packed nupkg' } else { 'project reference' }
    Write-Step "E2E (Playwright) on Umbraco $($Versions -join ', ') against the $mode"
    Initialize-NodeProject $E2EDir
    $frontend = Get-ConfigValue $Config 'Frontend'
    if ($frontend) { Initialize-NodeProject (Join-Path $Root $frontend.Dir) }
    Invoke-Native npx @('playwright', 'install', 'chromium') $E2EDir

    $results = New-Object System.Collections.Generic.List[object]
    foreach ($version in $Versions) {
        $site = Get-Site $version
        $result = [pscustomobject]@{ Version = $version; Mode = $mode; Ok = $false; Passed = 0; Failed = 0; Skipped = 0; Total = 0; Error = '' }
        $resultsFile = Join-Path $Artifacts "e2e/v$version.json"
        New-Item -ItemType Directory -Force (Split-Path $resultsFile) | Out-Null
        if (Test-Path $resultsFile) { Remove-Item $resultsFile -Force }
        $siteProcess = $null; $frontendProcess = $null
        $testEnv = @{
            UMBRACO_URL      = "https://localhost:$($site.Https)"
            FRONTEND_URL     = $(if ($frontend) { "http://localhost:$($site.Frontend)" } else { '' })
            UMBRACO_VERSION  = $version
            E2E_RESULTS_FILE = $resultsFile
        }
        $savedEnv = @{}
        try {
            Build-Site $site $UsePackage
            $siteProcess = Start-Site $site $UsePackage
            if ($frontend) { $frontendProcess = Start-Frontend $site }
            Write-Step "Playwright against Umbraco $version ($($site.Tfm), https://localhost:$($site.Https))"
            foreach ($key in $testEnv.Keys) {
                $savedEnv[$key] = [Environment]::GetEnvironmentVariable($key, 'Process')
                [Environment]::SetEnvironmentVariable($key, $testEnv[$key], 'Process')
            }
            try { Invoke-Native npx @('playwright', 'test') $E2EDir; $result.Ok = $true }
            catch { $result.Error = 'Playwright reported failures' }
        }
        catch { $result.Error = "$_"; Write-Host "    $_" -ForegroundColor Red }
        finally {
            foreach ($key in $savedEnv.Keys) { [Environment]::SetEnvironmentVariable($key, $savedEnv[$key], 'Process') }
            Stop-Tree $frontendProcess "frontend-v$version"
            Stop-Tree $siteProcess "site-v$version"
        }
        if (Test-Path $resultsFile) {
            $stats = (Get-Content $resultsFile -Raw | ConvertFrom-Json).stats
            $result.Passed = [int] $stats.expected + [int] $stats.flaky
            $result.Failed = [int] $stats.unexpected
            $result.Skipped = [int] $stats.skipped
            $result.Total = $result.Passed + $result.Failed + $result.Skipped
        }
        if ($result.Failed -gt 0 -or $result.Passed -eq 0) { $result.Ok = $false }
        $results.Add($result)
    }
    return , $results.ToArray()
}

function Invoke-Run([string] $Version, [bool] $UsePackage) {
    $site = Get-Site $Version
    Build-Site $site $UsePackage
    Assert-PortsFree @($site.Https, $site.Http) "Umbraco $Version site"
    $frontendProcess = $null
    $saved = @{}
    try {
        if (Get-ConfigValue $Config 'Frontend') {
            if (Get-Command npm -ErrorAction SilentlyContinue) {
                try { $frontendProcess = Start-Frontend $site } catch { Write-Warning "Example frontend not started: $_" }
            }
            else { Write-Warning 'npm not found on PATH: the example frontend is not started.' }
        }
        $siteEnv = Get-SiteEnvironment $site
        foreach ($key in $siteEnv.Keys) {
            $saved[$key] = [Environment]::GetEnvironmentVariable($key, 'Process')
            [Environment]::SetEnvironmentVariable($key, $siteEnv[$key], 'Process')
        }
        Write-Step "Umbraco $Version on https://localhost:$($site.Https)/umbraco (admin@example.com / 1234567890)$(if ($frontendProcess) { ", frontend http://localhost:$($site.Frontend)" }). Ctrl+C to stop."
        Push-Location $site.Dir
        $ErrorActionPreference = 'Continue'
        try { & dotnet (Get-SiteDll $site $UsePackage) }
        finally { $ErrorActionPreference = 'Stop'; Pop-Location }
    }
    finally {
        foreach ($key in $saved.Keys) { [Environment]::SetEnvironmentVariable($key, $saved[$key], 'Process') }
        Stop-Tree $frontendProcess "frontend-v$Version"
    }
}

function Invoke-CleanSites {
    Write-Step 'Delete site databases (umbraco/Data, umbraco/Logs)'
    foreach ($version in $SiteVersions) {
        $site = Get-Site $version
        foreach ($folder in @('umbraco/Data', 'umbraco/Logs')) {
            $path = Join-Path $site.Dir $folder
            if (Test-Path $path) { Remove-Item $path -Recurse -Force; Write-Host "    removed $path" -ForegroundColor DarkGray }
        }
    }
}

function Format-Result($Result) {
    if ($null -eq $Result) { return 'not run' }
    $text = "$(if ($Result.Ok) { 'PASS' } else { 'FAIL' }) $($Result.Passed)/$($Result.Total)"
    if ($Result.PSObject.Properties['Error'] -and $Result.Error) { $text += " - $($Result.Error -replace '\|', '/' -replace '\r?\n', ' ')" }
    return $text
}

function Write-VerifySummary($Steps, $Unit, $Pack, $E2E, [bool] $UsePackage, [bool] $Ok, [datetime] $Started) {
    $mode = if ($UsePackage) { 'packed nupkg' } else { 'project reference' }
    $node = if (Get-Command node -ErrorAction SilentlyContinue) { (& node --version) | Select-Object -First 1 } else { 'not found' }
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add("# Verify: $PackageId $PackageVersion")
    $lines.Add('')
    $lines.Add("- Result: **$(if ($Ok) { 'PASSED' } else { 'FAILED' })**")
    $lines.Add("- Run: $($Started.ToString('yyyy-MM-dd HH:mm')), $([int]((Get-Date) - $Started).TotalMinutes) min, on $([Environment]::MachineName)")
    $lines.Add("- .NET SDK $((& dotnet --version) | Select-Object -First 1), Node $node, PowerShell $($PSVersionTable.PSVersion)")
    $lines.Add('')
    $lines.Add('| Step | Result |')
    $lines.Add('|------|--------|')
    foreach ($key in $Steps.Keys) { $lines.Add("| $key | $($Steps[$key] -replace '\|', '/' -replace '\r?\n', ' ') |") }
    $lines.Add('')
    $lines.Add("| Umbraco | TFM | Unit tests | E2E (Playwright, $mode) |")
    $lines.Add('|---------|-----|------------|------------------------------|')
    foreach ($leg in $UnitLegs) {
        $u = @($Unit | Where-Object { $_.Key -eq $leg.Key }) | Select-Object -First 1
        $e = if ($leg.Key -eq 'floor') { $null } else { @($E2E | Where-Object { $_.Version -eq $leg.Key }) | Select-Object -First 1 }
        $eText = if ($leg.Key -eq 'floor') { 'n/a (unit tests only)' } else { Format-Result $e }
        $lines.Add("| $($leg.Label) | $($leg.Tfm) | $(Format-Result $u) | $eText |")
    }
    $lines.Add('')
    $lines.Add('## Package')
    $lines.Add('')
    if ($Pack) {
        $lines.Add("``artifacts/nupkg/$PackageId.$PackageVersion.nupkg``")
        $lines.Add('')
        foreach ($c in $Pack) { $lines.Add("- [$(if ($c.Ok) { 'x' } else { ' ' })] $($c.Name)$(if (-not $c.Ok -and $c.Detail) { " ($($c.Detail))" })") }
    }
    else { $lines.Add('not packed') }

    New-Item -ItemType Directory -Force $Artifacts | Out-Null
    $path = Join-Path $Artifacts 'verify-summary.md'
    Set-Content -Path $path -Value $lines -Encoding UTF8
    Write-Host ''
    $lines | ForEach-Object { Write-Host $_ }
    Write-Host ''
    Write-Host "Summary written to $path"
}

function Invoke-Verify([bool] $UsePackage) {
    $started = Get-Date
    $steps = [ordered]@{ 'clean-sites' = 'not run'; build = 'not run'; test = 'not run'; pack = 'not run'; e2e = 'not run' }
    $unit = @(); $pack = @(); $e2e = @()
    $ok = $true
    try {
        Invoke-CleanSites; $steps['clean-sites'] = 'PASS'
        $steps.build = 'FAIL'; Invoke-Build; $steps.build = 'PASS'
        $steps.test = 'FAIL'
        $unit = Invoke-Test
        $failedLegs = @($unit | Where-Object { -not $_.Ok })
        $steps.test = if ($failedLegs.Count -eq 0) { 'PASS' } else { $ok = $false; "FAIL ($(($failedLegs | ForEach-Object { $_.Label }) -join ', '))" }
        $steps.pack = 'FAIL'
        $pack = Invoke-Pack
        if (@($pack | Where-Object { -not $_.Ok }).Count -gt 0) { throw 'nupkg validation failed' }
        $steps.pack = 'PASS'
        $steps.e2e = 'FAIL'
        $e2e = Invoke-E2E $SiteVersions $UsePackage
        $failedSites = @($e2e | Where-Object { -not $_.Ok })
        $steps.e2e = if ($failedSites.Count -eq 0) { 'PASS' } else { $ok = $false; "FAIL ($(($failedSites | ForEach-Object { $_.Version }) -join ', '))" }
    }
    catch {
        $ok = $false
        $failed = @($steps.Keys | Where-Object { $steps[$_] -eq 'FAIL' }) | Select-Object -First 1
        if ($failed) { $steps[$failed] = "FAIL: $_" }
        Write-Host "    $_" -ForegroundColor Red
    }
    Write-VerifySummary $steps $unit $pack $e2e $UsePackage $ok $started
    return $ok
}

# ---------------------------------------------------------------------------------------------------------------------
# main
# ---------------------------------------------------------------------------------------------------------------------

$exitCode = 0
Push-Location $Root
try {
    if ($Package -and $Command -ne 'run') { throw "-Package only applies to 'run'. e2e and verify use the packed nupkg by default (-ProjectReference opts out)." }
    if ($ProjectReference -and @('e2e', 'verify') -notcontains $Command) { throw "-ProjectReference only applies to 'e2e' and 'verify' ('run' uses the project reference by default)." }

    switch ($Command) {
        'build' { Invoke-Build }
        'test' {
            $results = Invoke-Test
            $results | Format-Table Label, Tfm, Passed, Failed, Total, Ok -AutoSize | Out-Host
            if (@($results | Where-Object { -not $_.Ok }).Count -gt 0) { $exitCode = 1 }
        }
        'pack' {
            $checks = Invoke-Pack
            if (@($checks | Where-Object { -not $_.Ok }).Count -gt 0) { $exitCode = 1 }
        }
        'run' {
            $versions = @(Resolve-Versions $Umbraco)
            if (-not $Umbraco -or $versions.Count -ne 1) { throw "'run' needs exactly one version: ./build.ps1 run -Umbraco 17|18|19 [-Package]" }
            Invoke-Run $versions[0] $Package.IsPresent
        }
        'e2e' {
            $results = Invoke-E2E @(Resolve-Versions $Umbraco) (-not $ProjectReference.IsPresent)
            $results | Format-Table Version, Mode, Passed, Failed, Skipped, Ok, Error -AutoSize | Out-Host
            if (@($results | Where-Object { -not $_.Ok }).Count -gt 0) { $exitCode = 1 }
        }
        'verify' { if (-not (Invoke-Verify (-not $ProjectReference.IsPresent))) { $exitCode = 1 } }
        'clean-sites' { Invoke-CleanSites }
    }
}
catch {
    Write-Host ''
    Write-Host "$Command FAILED: $_" -ForegroundColor Red
    $exitCode = 1
}
finally {
    foreach ($process in @($script:Started)) { Stop-Tree $process "pid $($process.Id)" }
    Pop-Location
}
if ($exitCode -eq 0) { Write-Host ''; Write-Host "${Command}: OK" -ForegroundColor Green }
else { Write-Host ''; Write-Host "${Command}: FAILED" -ForegroundColor Red }
exit $exitCode
