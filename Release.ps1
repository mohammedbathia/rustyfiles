#requires -Version 7.2
[CmdletBinding()]
param([ValidateSet('Build','Publish','Verify')][string]$Mode = 'Build', [switch]$Offline)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 3
Set-Location -LiteralPath $PSScriptRoot
$root = $PSScriptRoot
$work = Join-Path $root '.mb'
$env:TEMP = $env:TMP = "$work\tmp"
$env:DOTNET_CLI_HOME = "$work\dotnet"
$env:DOTNET_CLI_TELEMETRY_OPTOUT = '1'
$env:DOTNET_GENERATE_ASPNET_CERTIFICATE = 'false'
$env:NUGET_PACKAGES = "$work\nuget"
$env:NUGET_HTTP_CACHE_PATH = "$work\nuget-http"
New-Item -ItemType Directory -Force -Path $env:TEMP, $env:DOTNET_CLI_HOME | Out-Null
$env:GIT_TERMINAL_PROMPT = '0'

function Invoke-Checked([string]$Command) {
    & $Command @args
    if ($LASTEXITCODE) { throw "$Command failed with exit code $LASTEXITCODE." }
}
function Get-Hash([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }
function Assert-Source {
    if ((git.exe branch --show-current) -cne $branch -or (git.exe rev-parse HEAD) -cne $commit -or
        (git.exe remote get-url --push origin) -cne "https://github.com/$repo.git" -or
        (git.exe status --porcelain --untracked-files=normal) -or $LASTEXITCODE) {
        throw "Commit your changes on $branch in the intended GitHub checkout, then retry."
    }
}
function Invoke-ReleaseScan([string]$Path) {
    $status = Get-MpComputerStatus
    if (!$status.AntivirusEnabled -or !$status.RealTimeProtectionEnabled) { throw 'Microsoft Defender is not active.' }
    $mp = Get-ChildItem -LiteralPath "$env:ProgramData\Microsoft\Windows Defender\Platform" -Directory |
        Sort-Object LastWriteTime -Descending | ForEach-Object { Join-Path $_.FullName 'MpCmdRun.exe' } |
        Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (!$mp -or (Get-AuthenticodeSignature -FilePath $mp).Status -ne 'Valid') { throw 'Could not verify Microsoft Defender.' }
    $started = Get-Date
    & $mp -Scan -ScanType 3 -File $Path
    if ($LASTEXITCODE) { throw "Defender scan failed for $Path." }
    $events = @(Get-CimInstance -Namespace 'root/Microsoft/Windows/Defender' -ClassName MSFT_MpThreatDetection |
        Where-Object { $_.InitialDetectionTime -ge $started.AddMinutes(-2) -and ($_.Resources -match [regex]::Escape($Path)) })
    if ($events.Count) { throw 'Defender flagged an artifact. Do not distribute this build.' }
    Write-Host "Scanned with Microsoft Defender $($status.AntivirusSignatureVersion)"
}

$repo = 'mohammedbathia/rustyfiles'
$branch = 'mb-stable'
$package = 'RustyFiles.MB'
$title = 'RustyFiles MB'
$version = [regex]::Match((Get-Content Cargo.toml -Raw), '(?m)^version = "([^"]+)"').Groups[1].Value
$tag = "mb-v$version"
$main = 'rustyfiles.exe'
$icon = 'crates\rf-app\assets\rustyfiles.ico'
$nuget = 'packaging\mb\NuGet.Config'

function Build-App {
    $env:CARGO_HOME = "$work\cargo"
    $env:CARGO_TARGET_DIR = "$work\target"
    $env:CARGO_BUILD_JOBS = '4'
    $env:CARGO_INCREMENTAL = '0'
    $env:CARGO_PROFILE_TEST_DEBUG = $env:CARGO_PROFILE_DEV_DEBUG = '0'
    $env:CARGO_ENCODED_RUSTFLAGS = @('-C','target-feature=+crt-static',"--remap-path-prefix=$root=rustyfiles","--remap-path-prefix=$env:USERPROFILE=builder") -join [char]31
    $env:RUSTYFILES_CONFIG_DIR = "$work\test-settings"
    $env:RUSTYFILES_MULTI_INSTANCE = '1'
    $env:RUSTYFILES_LOOK_INSTANCE = 'mb-installer-tests'
    New-Item -ItemType Directory -Force -Path $env:RUSTYFILES_CONFIG_DIR | Out-Null
    if (!$Offline) {
        cargo.exe fetch --locked --target x86_64-pc-windows-msvc
        if ($LASTEXITCODE) { throw 'Locked Cargo fetch failed.' }
    }
    cargo.exe test --frozen -p rf-app --lib -- installer:: bug_report_tests:: hover_media_tests:: hover_tip::tests:: preview::tests:: --test-threads=2
    if ($LASTEXITCODE) { throw 'Release tests failed.' }
    # DirectLook is built by rf-launcher. Only its compatibility executable is staged.
    cargo.exe build --release --frozen --jobs 4 -p rf-app -p rf-dialog -p rf-shellguard -p rf-elevate -p rf-launcher
    if ($LASTEXITCODE) { throw 'Release build failed.' }
    $files = 'rustyfiles.exe','directlook.exe','rustyfiles-shellguard.exe','rustyfiles-elevated.exe','rustyfiles_dialog.dll'
    foreach ($file in $files) { Copy-Item -LiteralPath "$work\target\release\$file" -Destination $stage }
    Copy-Item -LiteralPath LICENSE,THIRD-PARTY-NOTICES.md,packaging\mb\Velopack-LICENSE.txt -Destination $stage
}

if (!$IsWindows -or [System.Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture -ne 'X64') { throw 'Use PowerShell 7 on x64 Windows.' }
if ($version -cnotmatch '^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$') { throw 'Use a stable three-part version.' }
if ($Offline -and $Mode -ne 'Build') { throw '-Offline is for a cached build only.' }
$commit = Invoke-Checked git.exe rev-parse HEAD
Assert-Source
$files = @("$package-win-Setup.exe","$package-$version-full.nupkg",'releases.win.json','RELEASES')
$public = $files + 'SHA256SUMS.txt'
$receipt = "$work\$tag-build.json"
$notes = Join-Path $root 'RELEASE.md'

function Assert-Feed([string]$Folder) {
    $assets = @((Get-Content -Raw -LiteralPath "$Folder\releases.win.json" | ConvertFrom-Json).Assets)
    $item = $assets[0]
    $nupkg = Get-Item -LiteralPath (Join-Path $Folder $files[1])
    if ($assets.Count -ne 1 -or $item.PackageId -cne $package -or $item.Version -cne $version -or
        $item.Type -cne 'Full' -or $item.FileName -cne $files[1] -or $item.Size -ne $nupkg.Length -or
        $item.SHA256 -ne (Get-Hash $nupkg.FullName)) { throw 'Update feed does not match the release.' }
}
function Get-Manifest([string]$Folder) {
    foreach ($file in $files) { "$(Get-Hash (Join-Path $Folder $file))  $file" }
}

if ($Mode -eq 'Build') {
    $run = Join-Path $work ("builds\" + [guid]::NewGuid().ToString('N'))
    $stage = Join-Path $run 'stage'
    $out = Join-Path $run 'out'
    New-Item -ItemType Directory -Path $stage, $out | Out-Null
    $tools = "$work\tools"
    $vpk = "$tools\vpk.exe"
    if (!(Test-Path -LiteralPath $vpk) -and !$Offline) {
        dotnet.exe tool install vpk --tool-path $tools --version 1.2.161 --configfile $nuget
        if ($LASTEXITCODE) { throw 'Tool installation failed.' }
    }
    if (!(Test-Path -LiteralPath $vpk) -or !((dotnet.exe tool list --tool-path $tools) -match '^vpk\s+1\.2\.161\s')) {
        throw 'The packaging tool must be vpk 1.2.161.'
    }
    Build-App
    Assert-Source
    & $vpk --skip-updates pack -u $package -v $version -p $stage -e $main --packTitle $title --packAuthors 'mohammedbathia' --shortcuts StartMenuRoot -i $icon --delta None --releaseNotes $notes -r win-x64 -c win -o $out
    if ($LASTEXITCODE) { throw 'Packaging failed.' }
    Assert-Feed $out
    Get-Manifest $out | Set-Content -LiteralPath "$out\SHA256SUMS.txt" -Encoding ascii
    $hash = Get-Hash "$out\SHA256SUMS.txt"
    Invoke-ReleaseScan $stage
    Invoke-ReleaseScan $out
    Assert-Source
    [ordered]@{ repo=$repo; version=$version; commit=$commit; folder=$run; manifest=$hash } |
        ConvertTo-Json | Set-Content -LiteralPath $receipt -Encoding utf8
    Write-Host "Local build only. Check $out before publishing."
}

$record = Get-Content -LiteralPath $receipt -Raw | ConvertFrom-Json
$expected = if ($Mode -eq 'Verify') { Invoke-Checked git.exe rev-parse "refs/tags/$tag" } else { $commit }
if ($record.repo -cne $repo -or $record.version -cne $version -or $record.commit -cne $expected -or
    !([IO.Path]::GetFullPath($record.folder).StartsWith("$work\builds\",[StringComparison]::OrdinalIgnoreCase))) {
    throw 'The build does not match this checkout. Run the build again.'
}
$run = $record.folder
$out = Join-Path $run 'out'
function Assert-Files([string]$Folder) {
    Assert-Feed $Folder
    if ((Get-Hash "$Folder\SHA256SUMS.txt") -cne $record.manifest -or
        (Compare-Object @(Get-Manifest $Folder) @(Get-Content -LiteralPath "$Folder\SHA256SUMS.txt"))) {
        throw 'Release files have changed.'
    }
}
Assert-Files $out
if ($Mode -eq 'Build') { return }

function Assert-Remote {
    $refs = @(Invoke-Checked git.exe ls-remote --refs origin "refs/heads/$branch" "refs/tags/$tag")
    if ($refs.Count -ne 2 -or @($refs | Where-Object { !$_.StartsWith($commit + [char]9) }).Count) {
        throw 'The remote branch and release tag must both match the build commit.'
    }
}

if ($Mode -eq 'Publish') {
    if ((Invoke-Checked gh.exe api user --jq .login) -cne 'mohammedbathia') { throw 'Wrong GitHub account.' }
    $remote = Invoke-Checked gh.exe api "repos/$repo" | ConvertFrom-Json
    if ($remote.full_name -cne $repo -or $remote.private) { throw 'Unexpected GitHub destination.' }
    $releases = @(Invoke-Checked gh.exe api "repos/$repo/releases?per_page=100" | ConvertFrom-Json)
    $retryDraft = $false
    foreach ($release in $releases) {
        if ($release.tag_name -eq $tag) {
            if (!$release.draft -or $release.body -notmatch $commit) { throw "Release or unrelated draft $tag already exists." }
            $retryDraft = $true
        }
        if (!$release.draft -and !$release.prerelease -and $release.tag_name -match '^(?:mb-)?v(\d+\.\d+\.\d+)$' -and
            [version]$Matches[1] -ge [version]$version) { throw 'Choose a newer version.' }
    }
    Invoke-ReleaseScan $out
    Assert-Files $out
    Assert-Source
    if ((Invoke-Checked git.exe tag --list $tag)) {
        if ((Invoke-Checked git.exe rev-parse "refs/tags/$tag") -cne $commit) { throw 'Tag already belongs to another build.' }
    } else { Invoke-Checked git.exe tag $tag $commit }
    Invoke-Checked git.exe push --atomic origin "HEAD:refs/heads/$branch" "refs/tags/$tag"
    Assert-Remote
    $body = Get-Content -LiteralPath $notes -Raw
    $signature = (Get-MpComputerStatus).AntivirusSignatureVersion
    $scan = (Get-Date).ToUniversalTime().ToString('yyyy-MM-dd')
    $report = @(
        $body.Trim(), '',
        "Built from [commit $($commit.Substring(0,9))](https://github.com/$repo/commit/$commit) for x64 Windows.",
        "Microsoft Defender $signature reported no threats in the scanned release files on $scan UTC. A scan is a point-in-time result, and the installer is unsigned.",
        '', "The installer SHA-256 is **$(Get-Hash (Join-Path $out $files[0]))**. See SHA256SUMS.txt for the other files."
    )
    $report | Set-Content -LiteralPath "$run\published-notes.md" -Encoding utf8
    $uploads = @($public | ForEach-Object { Join-Path $out $_ })
    if (!$retryDraft) {
        gh.exe release create $tag --repo $repo --draft --verify-tag --title "$title $version" --notes-file "$run\published-notes.md" @uploads
        if ($LASTEXITCODE) { throw 'Draft creation or upload failed. Inspect GitHub before continuing.' }
    }
    $draft = Invoke-Checked gh.exe release view $tag --repo $repo --json 'isDraft,assets,tagName,body' | ConvertFrom-Json
    if (!$draft.isDraft -or $draft.tagName -cne $tag -or $draft.body -notmatch $commit -or
        @($draft.assets).Count -ne $public.Count) { throw 'Incomplete or unrelated draft.' }
    foreach ($name in $public) {
        $asset = @($draft.assets | Where-Object name -CEQ $name)
        $file = Get-Item -LiteralPath "$out\$name"
        if ($asset.Count -ne 1 -or $asset[0].size -ne $file.Length -or $asset[0].state -ne 'uploaded' -or
            $asset[0].digest -ne "sha256:$(Get-Hash $file.FullName)") { throw "Draft mismatch for $name." }
    }
    Assert-Remote
    Invoke-Checked gh.exe release edit $tag --repo $repo --draft=false --latest
}

# Read back the actual anonymous downloads, without a GitHub token or a local cache.
$check = Join-Path $run ('public-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $check | Out-Null
foreach ($name in $public) {
    $link = "https://github.com/$repo/releases/download/$tag/$name"
    curl.exe --fail --silent --show-error --location --proto '=https' --proto-redir '=https' --retry 4 --retry-all-errors --max-time 300 --output "$check\$name" $link
    if ($LASTEXITCODE -or (Get-Hash "$check\$name") -cne (Get-Hash "$out\$name")) { throw "Public download mismatch for $name." }
    Write-Host "Verified $name"
}
Invoke-ReleaseScan $check
Assert-Files $check
$latest = Invoke-RestMethod -Uri "https://api.github.com/repos/$repo/releases/latest" -Headers @{ 'User-Agent'='Windows-release-verification' }
if ($latest.tag_name -cne $tag -or $latest.draft -or $latest.prerelease) { throw 'Latest public release does not match.' }
Write-Host "Verified $($latest.html_url). Downloads are in $check."
