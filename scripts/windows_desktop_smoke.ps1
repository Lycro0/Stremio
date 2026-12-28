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
$app = Start-Process -FilePath "$PWD/target/release/stremio-native.exe" -PassThru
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
    if (!$app.HasExited) {
        $null = $app.CloseMainWindow()
        if (!$app.WaitForExit(3000)) { $app.Kill() }
    }
}
