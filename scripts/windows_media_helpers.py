"""Apply the Windows process flags to the pinned server in an ephemeral CI checkout."""
import json
from pathlib import Path
import subprocess

REV = "f585ab6eda9b1411034548c131bb0dc30c6f5f9e"


def patch(root):
    for relative, binary, expected in (
        ("server/src/routes/system.rs", "ffmpeg", 2),
        ("enginefs/src/engine.rs", "ffmpeg", 1),
        ("enginefs/src/engine.rs", "ffprobe", 1),
    ):
        path = root / relative
        code = path.read_text(encoding="utf8")
        call = f'tokio::process::Command::new("{binary}")'
        replacement = """{
            let mut child = %s;
            #[cfg(windows)]
            child.creation_flags(0x0800_0000); // CREATE_NO_WINDOW
            child
        }""" % call
        if code.count(replacement) == expected:
            continue
        if code.count(call) != expected:
            raise RuntimeError(f"Review updated {binary} launches in {relative}")
        path.write_text(code.replace(call, replacement), encoding="utf8")
        print(f"Configured {expected} windowless {binary} launches in {relative}")


if __name__ == "__main__":
    metadata = json.loads(subprocess.check_output([
        "cargo", "metadata", "--format-version", "1", "--locked",
        "--filter-platform", "x86_64-pc-windows-msvc",
    ]))
    server, = [p for p in metadata["packages"] if p["name"] == "server"
               and (p["source"] or "").endswith("#" + REV)]
    patch(Path(server["manifest_path"]).parents[1])
