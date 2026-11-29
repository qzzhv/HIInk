"""Build and verify the installable XTApp from this checkout."""
import argparse
import hashlib
import json
import shutil
import subprocess
import sys
from pathlib import Path
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--packer", type=Path, required=True, help="path to upstream xtpack.py")
    parser.add_argument("--output", type=Path, default=ROOT / "dist")
    parser.add_argument("--tag", help="release tag, e.g. v1.4.0")
    args = parser.parse_args()
    manifest = json.loads((ROOT / "app/manifest.json").read_text())
    expected_tag = "v" + manifest["version"]
    if args.tag is not None and args.tag != expected_tag:
        parser.error(f"manifest expects {expected_tag}, received {args.tag}")
    args.output.mkdir(parents=True, exist_ok=True)
    package = args.output / "HIInk.xtapp"
    with TemporaryDirectory() as temp:
        app = Path(temp) / "app"
        shutil.copytree(ROOT / "app", app)
        shutil.copyfile(ROOT / "LICENSE", app / "data/LICENSE.txt")
        subprocess.run([sys.executable, args.packer, app, "-o", package], check=True)
    inspector = args.packer.parent / "tools/vendor/xtapp.py"
    info = json.loads(subprocess.check_output([sys.executable, inspector, "info", package, "--json"]))
    for field in ("app_id", "display_name", "entry", "version", "api"):
        if info["manifest"][field] != manifest[field]:
            raise ValueError(f"unexpected {field} in package")
    if info["header"]["total_size"] != package.stat().st_size:
        raise ValueError("incomplete package")
    notices = args.output / "THIRD-PARTY-NOTICES.txt"
    shutil.copyfile(ROOT / "app/data" / notices.name, notices)
    checksums = [f"{hashlib.sha256(path.read_bytes()).hexdigest()}  {path.name}"
                 for path in (package, notices)]
    (args.output / "SHA256SUMS").write_text("\n".join(checksums) + "\n")


if __name__ == "__main__":
    main()
