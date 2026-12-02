param([switch]$NoStart, [switch]$CheckOnly, [string]$Ref = 'main')
$ErrorActionPreference = 'Stop'
$etaRoot = [IO.Path]::GetFullPath($PSScriptRoot).TrimEnd('\')
if ($Ref -ne 'main' -and $Ref -notmatch '^[a-fA-F0-9]{40}$') { throw 'Surum main veya 40 karakterlik commit kimligi olmali.' }

function Get-EtaSha256([string]$Path) {
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Find-EtaReleaseSource {
    $matches = @(Get-ChildItem -LiteralPath $env:USERPROFILE -Recurse -File -Filter 'release.json' -ErrorAction SilentlyContinue |
        Where-Object {
            $_.Directory.Name -eq 'Eta Control' -and
            (Test-Path -LiteralPath (Join-Path $_.Directory.FullName 'EtaControl_KurumPaketi.zip'))
        })
    if ($matches.Count -eq 0) { throw 'OneDrive/SharePoint Eta Control release klasoru bulunamadi.' }
    if ($matches.Count -ne 1) { throw ('Birden fazla Eta Control release kaynagi bulundu: ' + (($matches.FullName) -join ' | ')) }
    return $matches[0]
}

function Get-EtaValidatedRelease {
    $releaseFile = Find-EtaReleaseSource
    $release = Get-Content -LiteralPath $releaseFile.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
    if (-not ($release.version -is [string]) -or [string]::IsNullOrWhiteSpace($release.version)) { throw 'release.json version alani gecersiz.' }
    if ($release.package -ne 'EtaControl_KurumPaketi.zip') { throw 'release.json package adi beklenen deger degil.' }
    if (-not ($release.sha256 -is [string]) -or $release.sha256 -notmatch '^[a-fA-F0-9]{64}$') { throw 'release.json sha256 alani gecersiz.' }
    $sourcePackage = Join-Path $releaseFile.Directory.FullName $release.package
    if (-not (Test-Path -LiteralPath $sourcePackage)) { throw 'SharePoint/OneDrive kurum paketi bulunamadi.' }
    $expectedSha = $release.sha256.ToLowerInvariant()
    $sourceSha = Get-EtaSha256 $sourcePackage
    if ($sourceSha -ne $expectedSha) { throw ('Release SHA256 dogrulanamadi. Beklenen=' + $expectedSha + ' Gercek=' + $sourceSha) }
    return @{ File=$releaseFile; Manifest=$release; SourcePackage=$sourcePackage; ExpectedSha=$expectedSha; SourceSha=$sourceSha }
}

function Stop-EtaSafely {
    $state = Join-Path $etaRoot 'data\server.json'
    if (-not (Test-Path -LiteralPath $state)) { return }
    $server = Get-Content -LiteralPath $state -Raw | ConvertFrom-Json
    if ($server.url -match '^http://127\.0\.0\.1:87[0-9]{2}$') {
        $jobs = $null
        try { $jobs = Invoke-RestMethod ($server.url + '/api/jobs') -TimeoutSec 5 }
        catch {
            if (-not ($_.Exception -is [Net.WebException] -and $_.Exception.Status -eq [Net.WebExceptionStatus]::ConnectFailure)) {
                throw 'Calisma durumu okunamadi; uygulamayi kapatip yeniden deneyin.'
            }
        }
        if ($jobs -and $jobs.active) { throw 'Terminal islemi suruyor; guncelleme yapilmadi.' }
    }
    $python = Join-Path $etaRoot '.venv\Scripts\python.exe'
    if (-not (Test-Path -LiteralPath $python)) { throw 'Once uygulamayi kapatin veya KURULUM.ps1 dosyasini calistirin.' }
    & $python -m etacontrol --stop
    if ($LASTEXITCODE -ne 0) { throw 'Uygulama guvenle durdurulamadi.' }
}

function Get-EtaValidatedPublicRelease {
$releaseFile = Find-EtaReleaseSource
$publicFile = Join-Path $releaseFile.Directory.FullName 'public-source.json'
if (-not (Test-Path -LiteralPath $publicFile)) { throw 'public-source.json bulunamadi.' }
$public = Get-Content -LiteralPath $publicFile -Raw -Encoding UTF8 | ConvertFrom-Json
if (-not ($public.commit -is [string]) -or $public.commit -notmatch '^[a-fA-F0-9]{40}$') { throw 'public-source.json commit alani gecersiz.' }
if ($public.package -ne 'EtaControl_PublicSource.zip') { throw 'public-source.json package adi beklenen deger degil.' }
if (-not ($public.sha256 -is [string]) -or $public.sha256 -notmatch '^[a-fA-F0-9]{64}$') { throw 'public-source.json sha256 alani gecersiz.' }
if ($Ref -ne 'main' -and $public.commit.ToLowerInvariant() -ne $Ref.ToLowerInvariant()) { throw 'Istenen commit kurum public-source yayiniyla eslesmiyor.' }
$sourcePackage = Join-Path $releaseFile.Directory.FullName $public.package
if (-not (Test-Path -LiteralPath $sourcePackage)) { throw 'SharePoint/OneDrive public source paketi bulunamadi.' }
$expectedSha = $public.sha256.ToLowerInvariant()
$sourceSha = Get-EtaSha256 $sourcePackage
if ($sourceSha -ne $expectedSha) { throw ('Public source SHA256 dogrulanamadi. Beklenen=' + $expectedSha + ' Gercek=' + $sourceSha) }
return @{ Manifest=$public; SourcePackage=$sourcePackage; SourceSha=$sourceSha }
}

function Update-EtaPublicSource {
$git = Get-Command git.exe -ErrorAction SilentlyContinue
if ($git -and (Test-Path -LiteralPath (Join-Path $etaRoot '.git'))) {
$changes = & $git.Source -C $etaRoot status --porcelain --untracked-files=no
if ($LASTEXITCODE -ne 0 -or $changes) { throw 'Izlenen kodda yerel degisiklik var; otomatik guncelleme durduruldu.' }
if ($CheckOnly) { return @{ Mode='GIT'; Commit=$null; SourceSha=$null } }
if ($Ref -eq 'main') { & $git.Source -C $etaRoot pull --ff-only origin main }
else { & $git.Source -C $etaRoot fetch origin $Ref; if ($LASTEXITCODE -eq 0) { & $git.Source -C $etaRoot checkout --detach $Ref } }
if ($LASTEXITCODE -ne 0) { throw 'Git guncellemesi tamamlanmadi.' }
return @{ Mode='GIT'; Commit=(& $git.Source -C $etaRoot rev-parse HEAD).Trim(); SourceSha=$null }
}
$publicRelease = Get-EtaValidatedPublicRelease
if ($CheckOnly) { return @{ Mode='INSTITUTION_ZIP'; Commit=$publicRelease.Manifest.commit; SourceSha=$publicRelease.SourceSha } }
Add-Type -AssemblyName System.IO.Compression.FileSystem
$archive = [IO.Compression.ZipFile]::OpenRead($publicRelease.SourcePackage)
$backupRoot = Join-Path $etaRoot ('data\guncelleme_yedekleri\public_' + [Guid]::NewGuid().ToString('N'))
try {
$files = @()
foreach ($entry in $archive.Entries) {
if ($entry.FullName.EndsWith('/')) { continue }
$parts = $entry.FullName.Split('/'); if ($parts.Length -lt 2) { throw 'Gecersiz public source paketi.' }
$relative = [string]::Join('/', $parts[1..($parts.Length - 1)]); if ([string]::IsNullOrWhiteSpace($relative)) { continue }
if ($relative -match '(^|/)(\.\.|data|\.yerel|\.venv|node_modules|\.git)(/|$)' -or $relative -match ':|\\' -or $relative -match '\.(zip|sqlite3?|db|xls[xm]?|mac)$') { throw 'Public source paketinde yasakli yol var.' }
if ($relative.StartsWith('kurum/') -and $relative -notin @('kurum/README.md', 'kurum/.gitkeep')) { throw 'Public source paketi kurum dosyalarini degistiremez.' }
if ((($entry.ExternalAttributes -shr 16) -band 61440) -eq 40960) { throw 'Public source paketi sembolik baglanti iceremez.' }
$destination = [IO.Path]::GetFullPath((Join-Path $etaRoot $relative))
if (-not $destination.StartsWith($etaRoot + '\', [StringComparison]::OrdinalIgnoreCase)) { throw 'Public source yolu uygulama disina cikiyor.' }
$files += @{ Entry=$entry; Relative=$relative; Destination=$destination }
}
foreach ($file in $files) {
if (Test-Path -LiteralPath $file.Destination) { $backup=Join-Path $backupRoot $file.Relative; New-Item -ItemType Directory -Path ([IO.Path]::GetDirectoryName($backup)) -Force|Out-Null; Copy-Item -LiteralPath $file.Destination -Destination $backup }
New-Item -ItemType Directory -Path ([IO.Path]::GetDirectoryName($file.Destination)) -Force|Out-Null
$input=$file.Entry.Open(); try { $output=[IO.File]::Create($file.Destination); try{$input.CopyTo($output)}finally{$output.Dispose()} } finally {$input.Dispose()}
}
} finally { $archive.Dispose() }
Write-Host ('PUBLIC_CODE_BACKUP=' + $backupRoot)
return @{ Mode='INSTITUTION_ZIP'; Commit=$publicRelease.Manifest.commit; SourceSha=$publicRelease.SourceSha }
}
$release = Get-EtaValidatedRelease
$localPackage = Join-Path $etaRoot 'kurum\EtaControl_KurumPaketi.zip'
$localSha = if (Test-Path -LiteralPath $localPackage) { Get-EtaSha256 $localPackage } else { '' }
$packageAction = if ($localSha -eq $release.ExpectedSha) { 'UP_TO_DATE' } else { 'UPDATE_AVAILABLE' }
$publicResult = Update-EtaPublicSource
$publicMode = $publicResult.Mode

Write-Host ('PUBLIC_SOURCE=GitHub/' + $Ref)
Write-Host ('PUBLIC_MODE=' + $publicMode)
Write-Host ('PUBLIC_COMMIT=' + $(if ($publicResult.Commit) { $publicResult.Commit } else { 'GIT_CHECK_ONLY' }))
Write-Host ('PUBLIC_SOURCE_SHA256=' + $(if ($publicResult.SourceSha) { $publicResult.SourceSha } else { 'NOT_APPLICABLE' }))
Write-Host ('RELEASE_SOURCE=' + $release.File.Directory.FullName)
Write-Host ('RELEASE_VERSION=' + $release.Manifest.version)
Write-Host ('EXPECTED_SHA256=' + $release.ExpectedSha)
Write-Host ('SOURCE_SHA256=' + $release.SourceSha)
Write-Host ('LOCAL_SHA256=' + $(if ($localSha) { $localSha } else { 'MISSING' }))
Write-Host ('PACKAGE_ACTION=' + $packageAction)

if ($CheckOnly) {
    Write-Host 'FILES_CHANGED=0'
    Write-Host 'DATABASE_CHANGES=0'
    Write-Host 'GATE=ETA_UPDATE_V2_PRODUCTION_CHECK_PASS'
    exit 0
}

Stop-EtaSafely
$database = Join-Path $etaRoot 'data\eta.sqlite3'
$dbBefore = if (Test-Path -LiteralPath $database) { Get-EtaSha256 $database } else { '' }
$backupRoot = Join-Path $etaRoot ('data\guncelleme_yedekleri\institution_' + (Get-Date -Format 'yyyyMMdd_HHmmss') + '_' + [Guid]::NewGuid().ToString('N').Substring(0,8))
$tempPackage = Join-Path $etaRoot ('.yerel\kurum-update-' + [Guid]::NewGuid().ToString('N') + '.zip')
$packageChanged = $false
try {
    if ($packageAction -eq 'UPDATE_AVAILABLE') {
        New-Item -ItemType Directory -Path $backupRoot -Force | Out-Null
        if (Test-Path -LiteralPath $localPackage) { Copy-Item -LiteralPath $localPackage -Destination (Join-Path $backupRoot 'EtaControl_KurumPaketi.zip') }
        if (Test-Path -LiteralPath $database) { Copy-Item -LiteralPath $database -Destination (Join-Path $backupRoot 'eta.sqlite3') }
        New-Item -ItemType Directory -Path ([IO.Path]::GetDirectoryName($tempPackage)) -Force | Out-Null
        Copy-Item -LiteralPath $release.SourcePackage -Destination $tempPackage
        if ((Get-EtaSha256 $tempPackage) -ne $release.ExpectedSha) { throw 'Gecici kurum paketi SHA256 dogrulamasi basarisiz.' }
        New-Item -ItemType Directory -Path ([IO.Path]::GetDirectoryName($localPackage)) -Force | Out-Null
        Move-Item -LiteralPath $tempPackage -Destination $localPackage -Force
        if ((Get-EtaSha256 $localPackage) -ne $release.ExpectedSha) { throw 'Kurum paketi atomik degisim sonrasi SHA256 dogrulamasi basarisiz.' }
        $packageChanged = $true
    }
    & (Join-Path $etaRoot 'KURULUM.ps1') -NoStart
    if ($LASTEXITCODE -ne 0) { throw 'KURULUM.ps1 V2 sonrasi basarisiz.' }
    if ((Get-EtaSha256 $localPackage) -ne $release.ExpectedSha) { throw 'Final kurum paketi SHA256 beklenen release ile eslesmiyor.' }
    $dbAfter = if (Test-Path -LiteralPath $database) { Get-EtaSha256 $database } else { '' }
    Write-Host ('BACKUP_DIRECTORY=' + $(if ($packageChanged) { $backupRoot } else { 'NOT_REQUIRED' }))
    Write-Host ('PACKAGE_SHA256_AFTER=' + (Get-EtaSha256 $localPackage))
    Write-Host ('DATABASE_SHA256_BEFORE=' + $(if ($dbBefore) { $dbBefore } else { 'MISSING' }))
    Write-Host ('DATABASE_SHA256_AFTER=' + $(if ($dbAfter) { $dbAfter } else { 'MISSING' }))
    Write-Host ('PACKAGE_UPDATED=' + $(if ($packageChanged) { '1' } else { '0' }))
    Write-Host 'PRODUCTION_APPLIED=1'
    Write-Host 'GATE=ETA_UPDATE_V2_PRODUCTION_CANDIDATE_PASS'
    if (-not $NoStart) {
        $python = Join-Path $etaRoot '.venv\Scripts\python.exe'
        & $python -m etacontrol
    }
} catch {
    Write-Host ('FATAL=' + $_.Exception.Message)
    if ($packageChanged -and (Test-Path -LiteralPath (Join-Path $backupRoot 'EtaControl_KurumPaketi.zip'))) {
        Copy-Item -LiteralPath (Join-Path $backupRoot 'EtaControl_KurumPaketi.zip') -Destination $localPackage -Force
    }
    if ($packageChanged -and $dbBefore -and (Test-Path -LiteralPath (Join-Path $backupRoot 'eta.sqlite3'))) {
        Copy-Item -LiteralPath (Join-Path $backupRoot 'eta.sqlite3') -Destination $database -Force
    }
    if (Test-Path -LiteralPath $tempPackage) { Remove-Item -LiteralPath $tempPackage -Force -ErrorAction SilentlyContinue }
    Write-Host ('ROLLBACK_PACKAGE_SHA256=' + $(if (Test-Path -LiteralPath $localPackage) { Get-EtaSha256 $localPackage } else { 'MISSING' }))
    Write-Host ('ROLLBACK_DATABASE_SHA256=' + $(if (Test-Path -LiteralPath $database) { Get-EtaSha256 $database } else { 'MISSING' }))
    Write-Host 'PRODUCTION_APPLIED=0'
    Write-Host 'GATE=ETA_UPDATE_V2_PRODUCTION_CANDIDATE_FAIL'
    exit 1
}
