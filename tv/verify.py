"""Check the signed APK against the locally compiled application and resources."""
from pathlib import Path
import sys
import zipfile

signed = Path(sys.argv[1])
unsigned = Path("tv/build/tv-unsigned.apk")
with zipfile.ZipFile(signed) as apk, zipfile.ZipFile(unsigned) as reference:
    payload = [name for name in apk.namelist() if not name.startswith("META-INF/")]
    assert sorted(payload) == sorted(reference.namelist())
    for name in payload:
        assert apk.read(name) == reference.read(name), name
    assert "classes.dex" in payload
    forbidden = (
        b"Landroid/widget/PopupMenu;", b"Landroid/widget/Spinner;", b"Landroid/app/AlertDialog;",
        b"Landroid/widget/MediaController;", b"Landroid/widget/VideoView;",
        b"Landroid/widget/Toast;", b"Landroid/widget/SeekBar;", b"Landroid/widget/ProgressBar;",
        b"Landroidx/leanback/", b"Landroidx/media3/ui/", b"Lcom/google/android/exoplayer2/ui/",
        b"BrowseSupportFragment", b"PlaybackTransportControlGlue", b"android.settings.CAPTIONING_SETTINGS",
    )
    for name in payload:
        if name.endswith(".dex"):
            data = apk.read(name)
            for reference in forbidden:
                assert reference not in data, (name, reference)
    print("No stock TV menus, controllers or Leanback components in DEX")
    print("All APK payloads match the source build")
