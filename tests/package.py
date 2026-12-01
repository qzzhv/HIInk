"""Exercise the release verifier with an actual packaged HIInk."""
import argparse
import hmac
import importlib.util
import json
import sys
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase
from unittest.mock import patch

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from build_release import ROOT, stage_app, verify_package


def check_files(check, section, files, expected):
    check.assertCountEqual([name for name, _ in files], list(expected), f"{section} file names")
    for name, body in files:
        check.assertTrue(body == expected[name], f"{section} content differs for {name}")


def check_recipient_round_trip(check, packer, app, package):
    spec = importlib.util.spec_from_file_location("xtpack_under_test", packer)
    upstream = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(upstream)
    recipient = ec.generate_private_key(ec.SECP256R1())
    public = recipient.public_key().public_bytes(
        serialization.Encoding.X962, serialization.PublicFormat.UncompressedPoint)
    # Only this disposable package is addressed to the test recipient.
    with patch.object(upstream, "DEVICE_PUBKEY_HEX", public.hex()):
        upstream.pack(app, out=package)

    raw = package.read_bytes()
    xtapp = upstream.xtapp
    header, manifest = xtapp.read_licorice_container(raw)
    sections = xtapp.licorice_sections(raw)
    encrypted = xtapp.LICORICE_FEATURE_CODE | upstream.FEATURE_DATA
    check.assertEqual(header["feature_mask"] & encrypted, encrypted)
    key = xtapp.licorice_unwrap_dek(
        recipient.private_numbers().private_value,
        bytes.fromhex(manifest["dek_wrap_ephemeral_pub"]),
        bytes.fromhex(manifest["wrapped_dek_pack"]))

    expected_code = {p.relative_to(app).as_posix(): p.read_bytes() for p in app.rglob("*.lua")}
    check_files(check, "CODE", xtapp.read_licorice_code(raw, key), expected_code)
    offset, length = sections["data"]
    ciphertext = raw[offset:offset + length]
    check.assertTrue(hmac.compare_digest(xtapp.licorice_section_hmac(key, ciphertext),
                                         bytes.fromhex(manifest["hmac_data"])), "invalid DATA HMAC")
    plain = xtapp.licorice_ctr(key, bytes.fromhex(manifest["iv_data"]), ciphertext)
    expected_data = {p.name: p.read_bytes() for p in (app / "data").iterdir() if p.is_file()}
    expected_data["banks.tsv"] = dict(upstream.collect_data_files(app))["banks.tsv"]
    for widget in manifest.get("widgets", []):
        for layout in widget["layouts"].values():
            expected_data[layout] = (app / layout).read_bytes()
    check_files(check, "DATA", upstream.read_xtdt(plain), expected_data)

    damaged = bytearray(raw)
    offset, length = sections["code"]
    damaged[offset + length - 1] ^= 1
    with check.assertRaisesRegex(xtapp.XtappError, "hmac_code does not match"):
        xtapp.read_licorice_code(damaged, key)
    print(f"Authenticated and matched {len(expected_code)} scripts and {len(expected_data)} data files;"
          " single-bit CODE corruption rejected")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--packer", required=True, type=Path)
    parser.add_argument("package", type=Path)
    args = parser.parse_args()
    check = TestCase()

    with TemporaryDirectory() as temp:
        app = Path(temp) / "app"
        manifest = json.loads((ROOT / "app/manifest.json").read_text())
        manifest, icons = stage_app(app, args.packer, manifest)
        original = args.package.read_bytes()
        package = Path(temp) / args.package.name
        package.write_bytes(original)

        def verify():
            verify_package(package, args.packer, app, manifest, icons)

        verify()
        check_recipient_round_trip(check, args.packer, app, Path(temp) / "test-recipient.xtapp")
        replacement = original.replace(b'"data_files":', b'"some_files":', 1)
        package.write_bytes(replacement)
        with check.assertRaisesRegex(ValueError, "data_files"):
            verify()

        # The encrypted DATA descriptor is at 0x38. Leave its valid length intact.
        data_offset = int.from_bytes(original[0x38:0x3c], "little")
        data_length = int.from_bytes(original[0x3c:0x40], "little")
        damaged = bytearray(original)
        damaged[data_offset:data_offset + data_length] = bytes(data_length)
        package.write_bytes(damaged)
        with check.assertRaisesRegex(ValueError, "empty data section"):
            verify()

        damaged = bytearray(original)
        icon_offset = int.from_bytes(original[0x30:0x34], "little")
        icon_length = int.from_bytes(original[0x34:0x38], "little")
        damaged[icon_offset + icon_length - 1] ^= 1
        package.write_bytes(damaged)
        with check.assertRaisesRegex(ValueError, "packaged icon"):
            verify()

        package.write_bytes(original)
        (app / "new_module.lua").write_text("return true\n")
        with check.assertRaisesRegex(ValueError, "code section"):
            verify()
    print("Release package and four regression cases passed")


if __name__ == "__main__":
    main()
