#!/usr/bin/env python3
# simulator-host/pick_device.py
"""Select the best available iPhone Simulator UDID from `xcrun simctl list devices available -j`."""

import json
import re
import sys


def parse_ios_tuple(runtime_id: str):
    # e.g. com.apple.CoreSimulator.SimRuntime.iOS-26-5 -> (26, 5, 0)
    m = re.search(r"iOS[-.](\d+)(?:[-.](\d+))?(?:[-.](\d+))?", runtime_id)
    if not m:
        return (0, 0, 0)
    return (
        int(m.group(1)),
        int(m.group(2) or 0),
        int(m.group(3) or 0),
    )


def format_ios_label(runtime_id: str) -> str:
    ver = parse_ios_tuple(runtime_id)
    if ver[0] == 0:
        return runtime_id.split("SimRuntime.")[-1]
    if ver[2]:
        return f"iOS {ver[0]}.{ver[1]}.{ver[2]}"
    return f"iOS {ver[0]}.{ver[1]}"


def main():
    if len(sys.argv) < 2:
        sys.exit("Usage: pick_device.py <sims.json> [preferred_device_name]")

    sims_path = sys.argv[1]
    pref = (sys.argv[2] if len(sys.argv) > 2 else "iPhone 17").strip().lower()

    with open(sims_path, "r", encoding="utf-8") as f:
        data = json.load(f)

    candidates = []
    for rt, devs in data.get("devices", {}).items():
        if "iOS" not in rt:
            continue
        rt_tuple = parse_ios_tuple(rt)
        for d in devs:
            if not d.get("isAvailable", True):
                continue
            name = d.get("name", "").strip()
            if "iPhone" not in name:
                continue
            low = name.lower()
            score = 0
            if low == pref:
                score = 100
            elif low in ("iphone 17", "iphone 16", "iphone 17 pro", "iphone 16 pro"):
                # Best balance: Dynamic Island + ~25% fewer pixels to composite than Pro Max on 3-core CI VMs
                score = 85
            elif "plus" in low:
                score = 70
            elif "pro" in low and "max" not in low:
                score = 65
            elif "pro max" in low:
                score = 50
            else:
                score = 40
            candidates.append((rt_tuple, score, name, d["udid"], rt))

    if not candidates:
        sys.exit("No available iPhone Simulator device found")

    candidates.sort(reverse=True)
    _, _, name, udid, rt = candidates[0]
    print(f"{udid}|{name}|{format_ios_label(rt)}")


if __name__ == "__main__":
    main()
