"""Fetch only the headless playback modules. Pin each original archive before extraction."""
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
from pathlib import Path
import io
import subprocess
import zipfile

out = Path("build/media")
out.mkdir(parents=True, exist_ok=True)

def install(line):
    digest, path = line.split()
    android = path.startswith("androidx/")
    base = "https://dl.google.com/dl/android/maven2/" if android else "https://repo.maven.apache.org/maven2/"
    archive = out / Path(path).name
    if not archive.exists() or sha256(archive.read_bytes()).hexdigest() != digest:
        data = subprocess.check_output(["curl", "--retry", "3", "-fsSL", base + path])
        if sha256(data).hexdigest() != digest:
            raise ValueError("Digest mismatch for " + path)
        archive.write_bytes(data)
    if path.endswith(".aar"):
        with zipfile.ZipFile(archive) as package:
            archive = archive.with_suffix(".jar")
            classes = package.read("classes.jar")
            if "/media3-exoplayer/" in path:
                # The only reference to the AndroidX UI compatibility library is
                # the offline notification helper. Stremio handles downloads.
                with zipfile.ZipFile(io.BytesIO(classes)) as src, zipfile.ZipFile(archive, "w") as dest:
                    for entry in src.infolist():
                        if not entry.filename.startswith("androidx/media3/exoplayer/offline/DownloadNotificationHelper"):
                            dest.writestr(entry, src.read(entry))
            else:
                archive.write_bytes(classes)
    return str(archive.absolute())

with ThreadPoolExecutor(max_workers=5) as pool:
    print(":".join(pool.map(install, Path("media.lock").read_text().splitlines())))
