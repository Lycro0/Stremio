# Disposable hosted Windows runner only. Never touch an existing user install.
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') {
    throw "Expected a disposable hosted runner"
}
$dir = Join-Path $env:RUNNER_TEMP 'upgrade'
if (Test-Path $dir) { throw "Upgrade path already exists" }
$old = Join-Path $env:RUNNER_TEMP 'previous.exe'
Invoke-WebRequest 'https://github.com/Lycro0/Stremio/releases/download/v2.0.3/StremioSetup-v2.0.3-x64.exe' -OutFile $old
if ((Get-FileHash $old).Hash -ne 'f91b8f5faae70c08ebaebd30b8ee9e337d487890a5333f9c99f87f3c408013b5') { throw "Invalid baseline installer" }
function Install-StremioBuild($path, $version) {
    $process = Start-Process -FilePath $path -ArgumentList @('/VERYSILENT', '/NORESTART', '/SUPPRESSMSGBOXES', "/DIR=`"$dir`"") -PassThru -Wait
    if ($process.ExitCode -ne 0) { throw "Setup failed with $($process.ExitCode)" }
    $info = (Get-Item "$dir/stremio-native.exe").VersionInfo
    if ("$($info.FileMajorPart).$($info.FileMinorPart).$($info.FileBuildPart)" -ne $version) { throw "Incorrect application version $($info.FileVersion)" }
    foreach ($file in 'libmpv-2.dll','vcruntime140.dll','licenses/mpv/LICENSE.GPL') {
        if (!(Test-Path "$dir/$file")) { throw "Runtime missing $file" }
    }
}
Install-StremioBuild $old '2.0.3'
Set-Content "$dir/retained.txt" 'preserve'
Install-StremioBuild "$PWD/artifacts/StremioSetup-v3.0.0-x64.exe" '3.0.0'
if ((Get-Content "$dir/retained.txt") -ne 'preserve') { throw "Setup removed unrelated data" }
if ((Get-FileHash "$dir/stremio-native.exe").Hash -ne (Get-FileHash 'target/release/stremio-native.exe').Hash) { throw "Installed executable differs" }
