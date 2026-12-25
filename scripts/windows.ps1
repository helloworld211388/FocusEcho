#requires -Version 7.0
[CmdletBinding()]
param(
    [switch]$Package,
    [switch]$Install,
    [string]$MakeNSIS = 'makensis.exe'
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
Push-Location -LiteralPath (Split-Path -Parent $PSScriptRoot)
try {
    $manifest = 'Windows/Cargo.toml'
    $target = 'x86_64-pc-windows-msvc'
    $common = @('--manifest-path', $manifest, '--release', '--locked')
    npm.cmd --prefix ui ci --ignore-scripts --no-audit --no-fund
    if ($LASTEXITCODE) { throw 'npm ci failed' }
    npm.cmd --prefix ui test
    if ($LASTEXITCODE) { throw 'UI tests failed' }
    npm.cmd --prefix ui run build
    if ($LASTEXITCODE) { throw 'UI build failed' }
    cargo test @common
    if ($LASTEXITCODE) { throw 'Windows tests failed' }
    cargo build @common
    if ($LASTEXITCODE) { throw 'Windows build failed' }

    $metadata = cargo metadata --manifest-path $manifest --format-version 1 --locked --filter-platform $target | ConvertFrom-Json
    if ($LASTEXITCODE) { throw 'Cannot read Cargo metadata' }
    $app = $metadata.packages | Where-Object id -EQ $metadata.resolve.root
    $binary = Join-Path $metadata.target_directory 'release/FocusEcho.exe'
    if ((rustc -vV) -notcontains "host: $target") { throw 'Use an x86_64-pc-windows-msvc toolchain.' }
    New-Item -Path 'dist' -ItemType Directory -Force | Out-Null
    Copy-Item -LiteralPath $binary -Destination 'dist/FocusEcho.exe' -Force
    $notices = [System.Text.StringBuilder]::new()
    [void]$notices.AppendLine('FocusEcho for Windows | Third-party notices')
    [void]$notices.AppendLine('This software is based in part on the work of the Independent JPEG Group.')
    foreach ($dep in $metadata.packages | Sort-Object name, version) {
        if ($dep.id -eq $app.id) { continue }
        [void]$notices.AppendLine().AppendLine("$($dep.name) $($dep.version) | $($dep.license) | $($dep.repository)")
        $files = Get-ChildItem -LiteralPath (Split-Path -Parent $dep.manifest_path) -File |
            Where-Object Name -Match '^(LICEN[SC]E|COPYING|NOTICE|UNLICENSE)'
        if ($dep.name -like 'webview2-com*') { $files = Get-Item -LiteralPath 'Windows/webview2-rs-LICENSE.txt' }
        if (!$files) { throw "Missing license text for $($dep.name)" }
        foreach ($file in $files) {
            [void]$notices.AppendLine([IO.File]::ReadAllText($file.FullName))
        }
    }
    $notices.ToString() | Set-Content -LiteralPath 'dist/Windows-Notices.txt' -Encoding utf8
    if ($Package -or $Install) {
        & $MakeNSIS '/V2' '/INPUTCHARSET' 'UTF8' "/DVERSION=$($app.version)" 'Windows\setup.nsi'
        if ($LASTEXITCODE) { throw 'NSIS packaging failed' }
        $setup = (Get-Item -LiteralPath 'dist/FocusEcho-Windows-x64-Setup.exe').FullName
        $hash = (Get-FileHash -LiteralPath $setup -Algorithm SHA256).Hash.ToLowerInvariant()
        "$hash  $(Split-Path -Leaf $setup)" | Set-Content -LiteralPath "$setup.sha256" -Encoding utf8
        Write-Output $setup
        if ($Install) {
            $proc = Start-Process -FilePath $setup -ArgumentList '/S' -WindowStyle Hidden -Wait -PassThru
            if ($proc.ExitCode) { throw '安装失败。更新前请先从托盘退出 FocusEcho。' }
            Start-Process -FilePath (Join-Path $env:LOCALAPPDATA 'Programs/FocusEcho/FocusEcho.exe')
        }
    }
} finally {
    Pop-Location
}
