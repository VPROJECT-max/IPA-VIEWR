#!/usr/bin/env python3
# simulator-host/ipa_to_sim.py
"""Convert an unencrypted arm64 device .ipa (signed or unsigned) or simulator .app archive
and install + launch it on a booted Apple Silicon iOS Simulator using Xcode's vtool, codesign, and simctl."""

import json
import os
import plistlib
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import time
import zipfile

MACHO_MAGICS = {
    0xFEEDFACF, 0xCFFAEDFE,  # 64-bit Mach-O
    0xCAFEBABE, 0xBEBAFECA,  # Universal / Fat Mach-O
}

DEVICE_ONLY_CAPABILITIES = {
    "arm64", "armv7", "telephony", "sms", "gps", "location-services",
    "magnetometer", "gyroscope", "accelerometer", "nfc",
    "still-camera", "auto-focus-camera", "front-facing-camera", "camera-flash",
    "peer-peer", "bluetooth-le", "healthkit", "arkit", "metal",
}


def run_cmd(cmd, check=True):
    res = subprocess.run(cmd, capture_output=True, text=True)
    if check and res.returncode != 0:
        raise RuntimeError(
            f"Command failed ({res.returncode}): {' '.join(cmd)}\n{res.stderr.strip() or res.stdout.strip()}"
        )
    return res


_CACHED_SIM_SDK = None


def get_sim_sdk_version():
    global _CACHED_SIM_SDK
    if _CACHED_SIM_SDK:
        return _CACHED_SIM_SDK
    res = run_cmd(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-version"], check=False)
    ver = res.stdout.strip()
    _CACHED_SIM_SDK = ver if ver else "18.0"
    return _CACHED_SIM_SDK


def is_macho_file(path):
    if os.path.islink(path) or not os.path.isfile(path):
        return False
    try:
        with open(path, "rb") as f:
            head = f.read(4)
        if len(head) < 4:
            return False
        magic = struct.unpack("<I", head)[0]
        return magic in MACHO_MAGICS
    except OSError:
        return False


def clamp_minos(raw_minos: str, sim_sdk: str) -> str:
    try:
        raw_major = int(raw_minos.split(".")[0])
        sdk_major = int(sim_sdk.split(".")[0])
        if raw_major > sdk_major:
            return f"{sdk_major}.0"
        return raw_minos
    except Exception:
        return "18.0"


def patch_macho_for_simulator(bin_path, sim_sdk):
    show = run_cmd(["xcrun", "vtool", "-show-build", bin_path], check=False)
    out = show.stdout
    if "platform IOSSIMULATOR" in out or "platform 7" in out:
        return False

    # Strip embedded LC_CODE_SIGNATURE first so vtool can safely rewrite load commands on signed .ipa binaries
    os.chmod(bin_path, 0o755)
    run_cmd(["codesign", "--remove-signature", bin_path], check=False)

    # If fat binary containing multiple arches, thin to arm64 first
    lipo_info = run_cmd(["xcrun", "lipo", "-info", bin_path], check=False).stdout
    if "Architectures in the fat file" in lipo_info and "arm64" in lipo_info:
        thinned = bin_path + ".arm64"
        run_cmd(["xcrun", "lipo", bin_path, "-thin", "arm64", "-output", thinned])
        os.replace(thinned, bin_path)
        run_cmd(["codesign", "--remove-signature", bin_path], check=False)

    m = re.search(r"minos\s+([0-9]+(?:\.[0-9]+)*)", out)
    minos = clamp_minos(m.group(1) if m else "18.0", sim_sdk)

    patched = bin_path + ".sim"
    # Platform 7 = IOSSIMULATOR
    res = run_cmd([
        "xcrun", "vtool",
        "-arch", "arm64",
        "-set-build-version", "7", minos, sim_sdk,
        "-replace",
        "-output", patched,
        bin_path,
    ], check=False)
    if res.returncode != 0:
        run_cmd([
            "xcrun", "vtool",
            "-set-build-version", "7", minos, sim_sdk,
            "-replace",
            "-output", patched,
            bin_path,
        ])
    os.replace(patched, bin_path)
    os.chmod(bin_path, 0o755)
    return True


def patch_info_plist(plist_path, sim_sdk):
    with open(plist_path, "rb") as f:
        info = plistlib.load(f)

    info["CFBundleSupportedPlatforms"] = ["iPhoneSimulator"]
    info["DTPlatformName"] = "iphonesimulator"
    info["DTSDKName"] = f"iphonesimulator{sim_sdk}"

    min_os = str(info.get("MinimumOSVersion", "18.0"))
    info["MinimumOSVersion"] = clamp_minos(min_os, sim_sdk)

    caps = info.get("UIRequiredDeviceCapabilities")
    if isinstance(caps, list):
        filtered = [c for c in caps if str(c) not in DEVICE_ONLY_CAPABILITIES]
        if filtered:
            info["UIRequiredDeviceCapabilities"] = filtered
        else:
            info.pop("UIRequiredDeviceCapabilities", None)
    elif isinstance(caps, dict):
        for k in list(caps.keys()):
            if k in DEVICE_ONLY_CAPABILITIES:
                caps.pop(k, None)
        if not caps:
            info.pop("UIRequiredDeviceCapabilities", None)

    with open(plist_path, "wb") as f:
        plistlib.dump(info, f, fmt=plistlib.FMT_BINARY)
    return info


def strip_signatures_and_profiles(app_dir):
    for root, dirs, files in os.walk(app_dir, topdown=False):
        for f in files:
            if f in ("embedded.mobileprovision", "PkgInfo") and f == "embedded.mobileprovision":
                os.remove(os.path.join(root, f))
        for d in dirs:
            if d in ("_CodeSignature", "SC_Info"):
                shutil.rmtree(os.path.join(root, d), ignore_errors=True)


def adhoc_sign_bundle(app_dir):
    # Sign nested frameworks, dylibs, and appex bundles inside-out before signing top-level .app
    nested = []
    for root, dirs, files in os.walk(app_dir):
        for d in dirs:
            if d.endswith((".framework", ".appex", ".xpc")):
                nested.append(os.path.join(root, d))
        for f in files:
            if f.endswith(".dylib"):
                nested.append(os.path.join(root, f))

    nested.sort(key=lambda p: len(p), reverse=True)
    for item in nested:
        run_cmd(["codesign", "--force", "--sign", "-", "--timestamp=none", item], check=False)

    run_cmd(["codesign", "--force", "--sign", "-", "--timestamp=none", app_dir])


def install_ipa_on_simulator(ipa_path, udid="booted", launch=True):
    t0 = time.monotonic()
    sim_sdk = get_sim_sdk_version()

    with tempfile.TemporaryDirectory(prefix="ipaviewer_") as tmp:
        with zipfile.ZipFile(ipa_path, "r") as z:
            z.extractall(tmp)

        app_dir = None
        payload_dir = os.path.join(tmp, "Payload")
        search_root = payload_dir if os.path.isdir(payload_dir) else tmp
        for entry in os.listdir(search_root):
            if entry.endswith(".app"):
                app_dir = os.path.join(search_root, entry)
                break
        if not app_dir:
            raise RuntimeError("Archive does not contain a Payload/<App>.app bundle")

        strip_signatures_and_profiles(app_dir)

        main_plist_path = os.path.join(app_dir, "Info.plist")
        if not os.path.isfile(main_plist_path):
            raise RuntimeError("Missing Info.plist in .app bundle")

        main_info = patch_info_plist(main_plist_path, sim_sdk)
        bundle_id = main_info.get("CFBundleIdentifier")
        app_name = main_info.get("CFBundleDisplayName") or main_info.get("CFBundleName") or bundle_id
        if not bundle_id:
            raise RuntimeError("Missing CFBundleIdentifier in Info.plist")

        # Patch nested Info.plists (Frameworks / PlugIns)
        for root, _, files in os.walk(app_dir):
            if root == app_dir:
                continue
            if "Info.plist" in files:
                try:
                    patch_info_plist(os.path.join(root, "Info.plist"), sim_sdk)
                except Exception:
                    pass

        # Patch all Mach-O binaries inside the .app bundle to IOSSIMULATOR (platform 7)
        patched_count = 0
        for root, _, files in os.walk(app_dir):
            for f in files:
                full = os.path.join(root, f)
                if is_macho_file(full):
                    if patch_macho_for_simulator(full, sim_sdk):
                        patched_count += 1

        adhoc_sign_bundle(app_dir)

        # Install into booted Simulator; if a device-only PlugIns/*.appex fails installd check, retry without PlugIns
        install_res = run_cmd(["xcrun", "simctl", "install", udid, app_dir], check=False)
        stripped_plugins = False
        if install_res.returncode != 0:
            plugins_dir = os.path.join(app_dir, "PlugIns")
            if os.path.isdir(plugins_dir):
                shutil.rmtree(plugins_dir, ignore_errors=True)
                adhoc_sign_bundle(app_dir)
                stripped_plugins = True
                run_cmd(["xcrun", "simctl", "install", udid, app_dir], check=True)
            else:
                raise RuntimeError(f"simctl install failed: {install_res.stderr.strip() or install_res.stdout.strip()}")

        pid = None
        if launch:
            run_cmd(["xcrun", "simctl", "terminate", udid, bundle_id], check=False)
            launch_res = run_cmd(["xcrun", "simctl", "launch", udid, bundle_id], check=True)
            parts = launch_res.stdout.strip().split(":")
            if len(parts) >= 2 and parts[-1].strip().isdigit():
                pid = int(parts[-1].strip())

        elapsed_ms = round((time.monotonic() - t0) * 1000.0, 1)
        return {
            "ok": True,
            "bundleId": bundle_id,
            "appName": str(app_name),
            "patchedMachOs": patched_count,
            "strippedPlugins": stripped_plugins,
            "pid": pid,
            "simSdk": sim_sdk,
            "elapsedMs": elapsed_ms,
        }


if __name__ == "__main__":
    args = [a for a in sys.argv[1:] if a != "--no-launch"]
    do_launch = "--no-launch" not in sys.argv[1:]
    if len(args) < 1:
        print("Usage: ipa_to_sim.py [--no-launch] <path-to.ipa> [sim_udid]", file=sys.stderr)
        sys.exit(2)
    target_udid = args[1] if len(args) > 1 else "booted"
    result = install_ipa_on_simulator(args[0], udid=target_udid, launch=do_launch)
    print(json.dumps(result, indent=2))
