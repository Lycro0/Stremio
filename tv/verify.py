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
    print("All APK payloads match the source build")
