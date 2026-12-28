# Test only the freshly staged app on a disposable Windows runner.
$ErrorActionPreference = 'Stop'
$env:PATH = "$PWD/target/release/msvc-runtime;$env:PATH"
Add-Type @'
using System;
using System.Runtime.InteropServices;
public class DesktopCheck {
    [DllImport("user32.dll")] public static extern int GetSystemMetrics(int index);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hwnd, out Rect rect);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hwnd);
    public struct Rect { public int left, top, right, bottom; }
}
'@
# Software OpenGL lives exclusively in the disposable smoke test folder.
$stage = Join-Path $env:RUNNER_TEMP 'desktop-test'
New-Item -ItemType Directory -Path $stage -Force | Out-Null
Copy-Item target/release/stremio-native.exe,target/release/*.dll -Destination $stage
$mesa = Invoke-RestMethod 'https://api.github.com/repos/pal1000/mesa-dist-win/releases/tags/26.3.3'
$asset = $mesa.assets | Where-Object { $_.name -like 'mesa3d-*-release-msvc.7z' } | Select-Object -First 1
if (!$asset.digest) { throw "Missing Mesa package digest" }
$archive = Join-Path $env:RUNNER_TEMP 'mesa.7z'
Invoke-WebRequest $asset.browser_download_url -OutFile $archive
if ("sha256:$((Get-FileHash $archive).Hash)" -ne $asset.digest) { throw "Mesa checksum mismatch" }
7z e $archive "-o$stage" 'x64/*.dll' -y
if (!(Test-Path "$stage/opengl32.dll")) { throw 'OpenGL library unavailable' }
$env:GALLIUM_DRIVER = 'llvmpipe'
$env:LIBGL_ALWAYS_SOFTWARE = '1'
$app = Start-Process -FilePath "$stage/stremio-native.exe" -WorkingDirectory $stage -PassThru
try {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $observed = $false
    $fullscreen = $false
    $visible = @{}
    while ($timer.Elapsed.TotalSeconds -lt 15) {
        $app.Refresh()
        if ($app.HasExited) { throw "App exited with $($app.ExitCode) before smoke test completed" }
        if ($app.MainWindowHandle -ne 0) {
            $observed = $true
            $rect = New-Object DesktopCheck+Rect
            if ([DesktopCheck]::GetWindowRect($app.MainWindowHandle, [ref]$rect)) {
                $fullscreen = $rect.left -eq 0 -and $rect.top -eq 0 -and $rect.right -eq [DesktopCheck]::GetSystemMetrics(0) -and $rect.bottom -eq [DesktopCheck]::GetSystemMetrics(1)
            }
        }
        foreach ($proc in (Get-Process -Name cmd,ffmpeg,ffprobe,conhost -ErrorAction SilentlyContinue)) {
            if ([DesktopCheck]::IsWindowVisible($proc.MainWindowHandle)) { $visible[$proc.Id] = $proc.ProcessName }
        }
        Start-Sleep -Milliseconds 80
    }
    Write-Host "Desktop check window=$observed fullscreen=$fullscreen visible console candidates=$($visible.Count)"
    if (!$fullscreen -or !$observed) { throw 'No fullscreen window detected on hosted desktop' }
} finally {
    $log = "$env:LOCALAPPDATA/stremio-native/logs/stremio.log"
    if (Test-Path $log) { Get-Content $log -Tail 18 }
    if (!$app.HasExited) {
        $null = $app.CloseMainWindow()
        if (!$app.WaitForExit(3000)) { $app.Kill() }
    }
}
