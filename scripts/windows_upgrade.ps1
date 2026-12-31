# Disposable hosted Windows runner only. Never touch an existing user install.
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') {
    throw "Expected a disposable hosted runner"
}
$dir = Join-Path $env:RUNNER_TEMP 'upgrade'
if (Test-Path $dir) { throw "Upgrade path already exists" }
$old = Join-Path $env:RUNNER_TEMP 'previous.exe'
Invoke-WebRequest 'https://github.com/Lycro0/Stremio/releases/download/v3.6.0/StremioSetup-v3.6.0-x64.exe' -OutFile $old
if ((Get-FileHash $old).Hash -ne 'bf9f9252f95ed98c341d2145e876065de613b0214a89d7d47c9b62c193c76258') { throw "Invalid baseline installer" }
function Install-StremioBuild($path, $version) {
    $process = Start-Process -FilePath $path -ArgumentList @('/VERYSILENT', '/NORESTART', '/SUPPRESSMSGBOXES', "/DIR=`"$dir`"") -PassThru -Wait
    if ($process.ExitCode -ne 0) { throw "Setup failed with $($process.ExitCode)" }
    $info = (Get-Item "$dir/stremio-native.exe").VersionInfo
    if ("$($info.FileMajorPart).$($info.FileMinorPart).$($info.FileBuildPart)" -ne $version) { throw "Incorrect application version $($info.FileVersion)" }
    foreach ($file in 'libmpv-2.dll','vcruntime140.dll','licenses/mpv/LICENSE.GPL') {
        if (!(Test-Path "$dir/$file")) { throw "Runtime missing $file" }
    }
}
Install-StremioBuild $old '3.6.0'
Set-Content "$dir/retained.txt" 'preserve'
Install-StremioBuild "$PWD/artifacts/StremioSetup-v4.0.0-x64.exe" '4.0.0'
if ((Get-Content "$dir/retained.txt") -ne 'preserve') { throw "Setup removed unrelated data" }
if ((Get-FileHash "$dir/stremio-native.exe").Hash -ne (Get-FileHash 'target/release/stremio-native.exe').Hash) { throw "Installed executable differs" }
