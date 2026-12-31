# Test only the freshly staged app on a disposable Windows runner.
$ErrorActionPreference = 'Stop'
$env:PATH = "$PWD/target/release/msvc-runtime;$env:PATH"
Add-Type @'
using System;
using System.Runtime.InteropServices;
public class DesktopCheck {
    [DllImport("user32.dll")] public static extern int GetSystemMetrics(int index);
    [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hwnd, out Rect rect);
    [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr hwnd, int x, int y, int width, int height, bool repaint);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hwnd, uint message, IntPtr key, IntPtr flags);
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
function Save-WindowFrame($handle, $name) {
    if ($env:RUNNER_ENVIRONMENT -ne 'github-hosted') { return }
    $bounds = New-Object DesktopCheck+Rect
    if (![DesktopCheck]::GetWindowRect($handle, [ref]$bounds)) { return }
    # Capture only the staged process window on a disposable runner.
    try {
        Add-Type -AssemblyName System.Drawing
        $frame = [Drawing.Bitmap]::new(($bounds.right-$bounds.left), ($bounds.bottom-$bounds.top))
        try {
            $graphics = [Drawing.Graphics]::FromImage($frame)
            try { $graphics.CopyFromScreen($bounds.left, $bounds.top, 0, 0, $frame.Size) }
            finally { $graphics.Dispose() }
            $frame.Save("$PWD/smoke/$name.png", [Drawing.Imaging.ImageFormat]::Png)
        } finally { $frame.Dispose() }
    } catch {
        # Some hosted desktops have a window station but no readable framebuffer.
        Write-Warning "Framebuffer capture unavailable: $_"
    }
}
New-Item -ItemType Directory -Path smoke -Force | Out-Null
$timer = [Diagnostics.Stopwatch]::StartNew()
$app = Start-Process -FilePath "$stage/stremio-native.exe" -WorkingDirectory $stage -PassThru
try {
    $firstWindow = $null
    $observed = $false
    $fullscreen = $false
    $visible = @{}
    while ($timer.Elapsed.TotalSeconds -lt 15) {
        $app.Refresh()
        if ($app.HasExited) { throw "App exited with $($app.ExitCode) before smoke test completed" }
        if ($app.MainWindowHandle -ne 0) {
            if (!$observed) { $firstWindow = $timer.ElapsedMilliseconds }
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
    if ($visible.Count) { throw "A helper console became visible: $($visible.Values)" }
    [ordered]@{
        firstWindowMs = $firstWindow
        workingSetBytes = $app.WorkingSet64
        peakWorkingSetBytes = $app.PeakWorkingSet64
        cpuMs = $app.TotalProcessorTime.TotalMilliseconds
        fullscreen = $fullscreen
        observedMs = $timer.ElapsedMilliseconds
    } | ConvertTo-Json | Tee-Object -FilePath smoke/launch.json
    Save-WindowFrame $app.MainWindowHandle 'startup'
    # Exercise fullscreen transitions without sending global keys to the runner.
    $expected = $null
    foreach ($name in 'windowed', 'first-fullscreen', 'remembered', 'restored') {
        $null = [DesktopCheck]::PostMessage($app.MainWindowHandle, 0x100, [IntPtr]0x7A, [IntPtr]1)
        $null = [DesktopCheck]::PostMessage($app.MainWindowHandle, 0x101, [IntPtr]0x7A, [IntPtr](-1073741823))
        Start-Sleep -Seconds 2
        $app.Refresh()
        if ($app.HasExited -or !$app.MainWindowHandle) { throw 'Window lost during fullscreen transitions' }
        if (![DesktopCheck]::GetWindowRect($app.MainWindowHandle, [ref]$rect)) { throw 'Missing bounds' }
        if ($name -eq 'windowed') {
            $width = $rect.right - $rect.left
            $height = $rect.bottom - $rect.top
            if ($width -lt [DesktopCheck]::GetSystemMetrics(0) * 0.75) { throw 'Windowed width is too small' }
            Save-WindowFrame $app.MainWindowHandle $name
            # Let the native minimum apply on small virtual displays.
            $resizeWidth = if ($width -gt 1100) { $width - 53 } else { $width }
            $resizeHeight = if ($height -gt 680) { $height - 35 } else { $height }
            if (![DesktopCheck]::MoveWindow($app.MainWindowHandle, 0, 0, $resizeWidth, $resizeHeight, $true)) {
                throw 'Unable to resize staged window'
            }
            Start-Sleep -Seconds 1
            if (![DesktopCheck]::GetWindowRect($app.MainWindowHandle, [ref]$rect)) { throw 'Missing resized bounds' }
            $expected = @(($rect.right - $rect.left), ($rect.bottom - $rect.top))
            continue
        }
        if ($name -eq 'remembered') {
            $width = $rect.right - $rect.left
            $height = $rect.bottom - $rect.top
            Write-Host "Window size after fullscreen toggle ${width}x${height}, expected $expected"
            if ([Math]::Abs($width - $expected[0]) -gt 2 -or [Math]::Abs($height - $expected[1]) -gt 2) {
                throw 'Window size was lost across fullscreen'
            }
        }
        Save-WindowFrame $app.MainWindowHandle $name
    }
    # Only address the staged process. The first-run card is centered.
    $hwnd = $app.MainWindowHandle
    if (![DesktopCheck]::GetWindowRect($hwnd, [ref]$rect) -or
        $rect.left -ne 0 -or $rect.top -ne 0 -or
        $rect.right -ne [DesktopCheck]::GetSystemMetrics(0) -or
        $rect.bottom -ne [DesktopCheck]::GetSystemMetrics(1)) {
        throw 'F11 did not restore fullscreen'
    }
    $scale = [DesktopCheck]::GetDpiForWindow($hwnd) / 96.0
    $x = [int]($rect.right / 2 - [Math]::Min(340 * $scale, $rect.right * 0.475) + 70 * $scale)
    $y = [int]($rect.bottom / 2 + [Math]::Min(260 * $scale, $rect.bottom * 0.45) - 37 * $scale)
    $position = [IntPtr](($y -shl 16) -bor $x)
    foreach ($message in 0x200, 0x201, 0x202) {
        $key = if ($message -eq 0x201) { 1 } else { 0 }
        if (![DesktopCheck]::PostMessage($hwnd, $message, [IntPtr]$key, $position)) {
            throw 'Unable to post setup input'
        }
        Start-Sleep -Milliseconds 100
    }
    Start-Sleep -Seconds 2
    $app.Refresh()
    if ($app.HasExited -or !$app.MainWindowHandle) { throw 'Window lost during onboarding' }
    Save-WindowFrame $app.MainWindowHandle 'after-setup'
} finally {
    $log = "$env:LOCALAPPDATA/stremio-native/logs/stremio.log"
    if (Test-Path $log) { Get-Content $log -Tail 18 }
    if (!$app.HasExited) {
        $null = $app.CloseMainWindow()
        if (!$app.WaitForExit(3000)) { $app.Kill() }
    }
}
