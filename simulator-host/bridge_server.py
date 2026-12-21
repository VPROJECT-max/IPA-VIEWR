#!/usr/bin/env python3
# simulator-host/bridge_server.py
"""High-FPS Apple Silicon iOS Simulator Bridge for IPA Viewer Windows Studio.

- Authenticates every HTTP & WebSocket connection via constant-time Bearer token check.
- Reads live MJPEG frames from WebDriverAgent (127.0.0.1:9100) via raw TCP Content-Length framing
  with zero-queue-bloat latest-frame delivery (automatic fallback to simctl screenshot if WDA reconnects).
- Launches & activates apps through WebDriverAgent (/wda/apps/launch) so WDA's active XCUIApplication
  always matches the foreground .ipa without SpringBoard IPC stalls.
- Serializes W3C touch taps, smooth drags/swipes, scroll wheel, keyboard input, hardware buttons, and rotation
  to WebDriverAgent (127.0.0.1:8100) with waitForIdleTimeout=0 and shouldWaitForQuiescence=false.
"""

import asyncio
import hmac
import json
import os
import re
import sys
import tempfile
import time
from urllib.parse import urlparse
from aiohttp import web, ClientSession, ClientTimeout

from ipa_to_sim import install_ipa_on_simulator

WDA_HTTP = os.environ.get("WDA_URL", "http://127.0.0.1:8100")
WDA_MJPEG = os.environ.get("WDA_MJPEG_URL", "http://127.0.0.1:9100")
SIM_UDID = os.environ.get("SIM_UDID", "booted")
DEVICE_NAME = os.environ.get("SIM_DEVICE_NAME", "iPhone 16 Plus")
IOS_VERSION = os.environ.get("SIM_IOS_VERSION", "iOS 26.5")
LISTEN_HOST = os.environ.get("BRIDGE_HOST", "127.0.0.1")
LISTEN_PORT = int(os.environ.get("BRIDGE_PORT", "8765"))
AUTH_TOKEN = os.environ.get("IPA_VIEWER_TOKEN", "").strip()
MAX_SESSION_SECONDS = int(os.environ.get("MAX_SESSION_SECONDS", "3300"))  # 55 min safety cap

CONTENT_LEN_RE = re.compile(rb"Content-Length:\s*(\d+)", re.IGNORECASE)


class BridgeState:
    def __init__(self):
        self.http: ClientSession | None = None
        self.wda_session_id: str | None = None
        self.active_bundle_id: str = ""
        self.last_input_status: str = "init"
        self.point_width: int = 430
        self.point_height: int = 932
        self.orientation: str = "PORTRAIT"
        self.latest_jpeg: bytes | None = None
        self.frame_seq: int = 0
        self.frame_cond = asyncio.Condition()
        self.input_lock = asyncio.Lock()
        self.clients: set[web.WebSocketResponse] = set()
        self.installed_apps: list[dict] = []
        self.shutdown_event = asyncio.Event()
        self.started_at = time.monotonic()
        self.last_activity = time.monotonic()


STATE = BridgeState()


def check_auth(request: web.Request) -> bool:
    if not AUTH_TOKEN:
        return True
    hdr = request.headers.get("Authorization", "")
    candidate = ""
    if hdr.startswith("Bearer "):
        candidate = hdr[7:].strip()
    elif "X-Viewer-Token" in request.headers:
        candidate = request.headers["X-Viewer-Token"].strip()
    elif "token" in request.query:
        candidate = request.query["token"].strip()
    if not candidate:
        return False
    return hmac.compare_digest(candidate.encode("utf-8"), AUTH_TOKEN.encode("utf-8"))


async def ensure_wda_session():
    assert STATE.http is not None
    if STATE.wda_session_id:
        try:
            async with STATE.http.get(
                f"{WDA_HTTP}/session/{STATE.wda_session_id}/window/size",
                timeout=ClientTimeout(total=3),
            ) as r:
                if r.status == 200:
                    data = await r.json()
                    val = data.get("value") or {}
                    if val.get("width") and val.get("height"):
                        STATE.point_width = int(val["width"])
                        STATE.point_height = int(val["height"])
                    return STATE.wda_session_id
        except Exception:
            STATE.wda_session_id = None

    payload = {
        "capabilities": {
            "alwaysMatch": {
                "appium:settings[defaultActiveApplication]": "auto",
                "appium:settings[waitForIdleTimeout]": 0,
                "appium:settings[shouldWaitForQuiescence]": False,
                "appium:settings[animationCoolOffTimeout]": 0,
                "appium:settings[mjpegServerFramerate]": 24,
                "appium:settings[mjpegServerScreenshotQuality]": 40,
                "appium:settings[mjpegScalingFactor]": 35,
            }
        }
    }
    async with STATE.http.post(f"{WDA_HTTP}/session", json=payload, timeout=ClientTimeout(total=15)) as r:
        data = await r.json()
        val = data.get("value") or {}
        sid = val.get("sessionId") or data.get("sessionId")
        if not sid:
            raise RuntimeError(f"Failed to create WDA session: {data}")
        STATE.wda_session_id = sid

    settings_body = {
        "settings": {
            "defaultActiveApplication": "auto",
            "waitForIdleTimeout": 0,
            "shouldWaitForQuiescence": False,
            "animationCoolOffTimeout": 0,
            "mjpegServerFramerate": 24,
            "mjpegServerScreenshotQuality": 40,
            "mjpegScalingFactor": 35,
        }
    }
    try:
        async with STATE.http.post(
            f"{WDA_HTTP}/session/{sid}/appium/settings",
            json=settings_body,
            timeout=ClientTimeout(total=5),
        ) as _:
            pass
    except Exception:
        pass

    if STATE.active_bundle_id:
        try:
            async with STATE.http.post(
                f"{WDA_HTTP}/session/{sid}/wda/apps/activate",
                json={"bundleId": STATE.active_bundle_id},
                timeout=ClientTimeout(total=6),
            ) as _:
                pass
        except Exception:
            pass

    try:
        async with STATE.http.get(f"{WDA_HTTP}/session/{sid}/window/size", timeout=ClientTimeout(total=4)) as r:
            if r.status == 200:
                sz = (await r.json()).get("value") or {}
                if sz.get("width") and sz.get("height"):
                    STATE.point_width = int(sz["width"])
                    STATE.point_height = int(sz["height"])
    except Exception:
        pass

    return sid


async def wda_launch_app(bundle_id: str):
    """Launch (or restart) an installed Simulator app directly through WDA so touch actions target it immediately."""
    assert STATE.http is not None
    STATE.active_bundle_id = bundle_id
    sid = await ensure_wda_session()
    try:
        async with STATE.http.post(
            f"{WDA_HTTP}/session/{sid}/wda/apps/terminate",
            json={"bundleId": bundle_id},
            timeout=ClientTimeout(total=4),
        ) as _:
            pass
    except Exception:
        pass

    async with STATE.http.post(
        f"{WDA_HTTP}/session/{sid}/wda/apps/launch",
        json={"bundleId": bundle_id},
        timeout=ClientTimeout(total=10),
    ) as r:
        if r.status >= 400:
            # Fallback to simctl launch + WDA activate
            proc = await asyncio.create_subprocess_exec(
                "xcrun", "simctl", "launch", "--terminate-running-process", SIM_UDID, bundle_id
            )
            await proc.communicate()
            async with STATE.http.post(
                f"{WDA_HTTP}/session/{sid}/wda/apps/activate",
                json={"bundleId": bundle_id},
                timeout=ClientTimeout(total=5),
            ) as _:
                pass


async def publish_frame(jpeg_bytes: bytes):
    if not jpeg_bytes or len(jpeg_bytes) < 128 or not jpeg_bytes.startswith(b"\xff\xd8"):
        return
    STATE.latest_jpeg = jpeg_bytes
    STATE.frame_seq += 1
    async with STATE.frame_cond:
        STATE.frame_cond.notify_all()


async def capture_simctl_jpeg() -> bytes | None:
    try:
        proc = await asyncio.create_subprocess_exec(
            "xcrun", "simctl", "io", SIM_UDID, "screenshot", "--type=jpeg", "-",
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.DEVNULL,
        )
        out, _ = await asyncio.wait_for(proc.communicate(), timeout=3.0)
        if out and out.startswith(b"\xff\xd8"):
            return out
    except Exception:
        pass
    return None


async def mjpeg_ingester():
    """Consume WDA port 9100 MJPEG stream over raw TCP using exact Content-Length framing."""
    parsed = urlparse(WDA_MJPEG)
    host = parsed.hostname or "127.0.0.1"
    port = parsed.port or 9100
    path = parsed.path or "/"

    while not STATE.shutdown_event.is_set():
        writer = None
        try:
            await ensure_wda_session()
            reader, writer = await asyncio.wait_for(asyncio.open_connection(host, port), timeout=5.0)
            req = f"GET {path} HTTP/1.0\r\nHost: {host}:{port}\r\nUser-Agent: IpaViewerBridge/1.0\r\n\r\n"
            writer.write(req.encode("ascii"))
            await writer.drain()

            status_hdr = await asyncio.wait_for(reader.readuntil(b"\r\n\r\n"), timeout=8.0)
            if b"200" not in status_hdr.splitlines()[0]:
                raise RuntimeError(f"MJPEG bad status: {status_hdr[:80]!r}")

            while not STATE.shutdown_event.is_set():
                part_hdr = await asyncio.wait_for(reader.readuntil(b"\r\n\r\n"), timeout=10.0)
                m = CONTENT_LEN_RE.search(part_hdr)
                if not m:
                    continue
                frame_len = int(m.group(1))
                if frame_len <= 0 or frame_len > 20 * 1024 * 1024:
                    raise RuntimeError(f"Invalid MJPEG Content-Length: {frame_len}")
                frame = await asyncio.wait_for(reader.readexactly(frame_len), timeout=10.0)
                await publish_frame(frame)
        except Exception:
            fallback = await capture_simctl_jpeg()
            if fallback:
                await publish_frame(fallback)
            await asyncio.sleep(0.2)
        finally:
            if writer is not None:
                try:
                    writer.close()
                    await writer.wait_closed()
                except Exception:
                    pass


async def wda_tap(x: float, y: float):
    sid = await ensure_wda_session()
    ix, iy = int(round(x)), int(round(y))
    actions = {
        "actions": [
            {
                "type": "pointer",
                "id": "finger1",
                "parameters": {"pointerType": "touch"},
                "actions": [
                    {"type": "pointerMove", "duration": 0, "origin": "viewport", "x": ix, "y": iy},
                    {"type": "pointerDown", "button": 0},
                    {"type": "pause", "duration": 65},
                    {"type": "pointerUp", "button": 0},
                ],
            }
        ]
    }
    async with STATE.http.post(f"{WDA_HTTP}/session/{sid}/actions", json=actions, timeout=ClientTimeout(total=5)) as r:
        body = await r.text()
        STATE.last_input_status = f"tap({ix},{iy})->{r.status}"
        if r.status >= 400:
            print(f"[bridge] wda_tap HTTP {r.status}: {body[:200]}", flush=True)
            STATE.wda_session_id = None


async def wda_drag(x1: float, y1: float, x2: float, y2: float, duration_ms: int):
    sid = await ensure_wda_session()
    dur = max(80, min(2500, int(duration_ms)))
    ix1, iy1, ix2, iy2 = int(round(x1)), int(round(y1)), int(round(x2)), int(round(y2))
    actions = {
        "actions": [
            {
                "type": "pointer",
                "id": "finger1",
                "parameters": {"pointerType": "touch"},
                "actions": [
                    {"type": "pointerMove", "duration": 0, "origin": "viewport", "x": ix1, "y": iy1},
                    {"type": "pointerDown", "button": 0},
                    {"type": "pause", "duration": 35},
                    {"type": "pointerMove", "duration": dur, "origin": "viewport", "x": ix2, "y": iy2},
                    {"type": "pointerUp", "button": 0},
                ],
            }
        ]
    }
    async with STATE.http.post(f"{WDA_HTTP}/session/{sid}/actions", json=actions, timeout=ClientTimeout(total=6)) as r:
        STATE.last_input_status = f"drag({ix1},{iy1}->{ix2},{iy2})->{r.status}"
        if r.status >= 400:
            STATE.wda_session_id = None


async def wda_keys(text: str):
    if not text:
        return
    sid = await ensure_wda_session()
    chars = list(text)
    async with STATE.http.post(
        f"{WDA_HTTP}/session/{sid}/wda/keys",
        json={"value": chars},
        timeout=ClientTimeout(total=4),
    ) as r:
        STATE.last_input_status = f"keys({len(chars)})->{r.status}"


async def wda_button(name: str):
    if name == "home":
        STATE.active_bundle_id = ""
        async with STATE.http.post(f"{WDA_HTTP}/wda/homescreen", json={}, timeout=ClientTimeout(total=4)) as _:
            pass
    else:
        sid = await ensure_wda_session()
        async with STATE.http.post(
            f"{WDA_HTTP}/session/{sid}/wda/pressButton",
            json={"name": name},
            timeout=ClientTimeout(total=4),
        ) as _:
            pass


async def wda_rotate(orientation: str):
    sid = await ensure_wda_session()
    target = "LANDSCAPE" if orientation.upper().startswith("LAND") else "PORTRAIT"
    async with STATE.http.post(
        f"{WDA_HTTP}/session/{sid}/orientation",
        json={"orientation": target},
        timeout=ClientTimeout(total=5),
    ) as _:
        pass
    STATE.orientation = target
    STATE.wda_session_id = None
    await ensure_wda_session()
    await broadcast_json(build_hello_payload())


def build_hello_payload() -> dict:
    return {
        "type": "hello",
        "pointWidth": STATE.point_width,
        "pointHeight": STATE.point_height,
        "orientation": STATE.orientation,
        "deviceName": DEVICE_NAME,
        "iosVersion": IOS_VERSION,
        "installedApps": STATE.installed_apps,
    }


async def broadcast_json(obj: dict):
    msg = json.dumps(obj)
    for ws in list(STATE.clients):
        try:
            await ws.send_str(msg)
        except Exception:
            pass


async def handle_control_message(ws: web.WebSocketResponse, msg_obj: dict):
    STATE.last_activity = time.monotonic()
    kind = msg_obj.get("type", "")
    if kind == "ping":
        await ws.send_str(json.dumps({"type": "pong", "ts": msg_obj.get("ts", 0)}))
        return
    if kind == "shutdown":
        await ws.send_str(json.dumps({"type": "shutting_down"}))
        STATE.shutdown_event.set()
        return

    async with STATE.input_lock:
        if kind == "tap":
            await wda_tap(float(msg_obj["x"]), float(msg_obj["y"]))
        elif kind == "drag":
            await wda_drag(
                float(msg_obj["x1"]), float(msg_obj["y1"]),
                float(msg_obj["x2"]), float(msg_obj["y2"]),
                int(msg_obj.get("durationMs", 220)),
            )
        elif kind == "keys":
            await wda_keys(str(msg_obj.get("text", "")))
        elif kind == "button":
            await wda_button(str(msg_obj.get("name", "home")))
        elif kind == "rotate":
            await wda_rotate(str(msg_obj.get("orientation", "PORTRAIT")))
        elif kind == "launch":
            bid = str(msg_obj.get("bundleId", "")).strip()
            if bid:
                await wda_launch_app(bid)


async def frame_sender_loop(ws: web.WebSocketResponse):
    last_sent = -1
    if STATE.latest_jpeg:
        try:
            await ws.send_bytes(STATE.latest_jpeg)
            last_sent = STATE.frame_seq
        except Exception:
            return
    while not ws.closed and not STATE.shutdown_event.is_set():
        async with STATE.frame_cond:
            if STATE.frame_seq == last_sent:
                try:
                    await asyncio.wait_for(STATE.frame_cond.wait(), timeout=2.0)
                except asyncio.TimeoutError:
                    continue
            seq = STATE.frame_seq
            frame = STATE.latest_jpeg
        if frame and seq != last_sent:
            try:
                await ws.send_bytes(frame)
                last_sent = seq
            except Exception:
                return


async def handle_ws(request: web.Request) -> web.StreamResponse:
    if not check_auth(request):
        return web.Response(status=401, text="Unauthorized")

    ws = web.WebSocketResponse(max_msg_size=64 * 1024 * 1024, heartbeat=20.0)
    await ws.prepare(request)
    STATE.clients.add(ws)
    STATE.last_activity = time.monotonic()

    try:
        await ensure_wda_session()
    except Exception:
        pass

    await ws.send_str(json.dumps(build_hello_payload()))
    sender_task = asyncio.create_task(frame_sender_loop(ws))
    try:
        async for msg in ws:
            if msg.type == web.WSMsgType.TEXT:
                try:
                    data = json.loads(msg.data)
                    asyncio.create_task(handle_control_message(ws, data))
                except Exception as e:
                    await ws.send_str(json.dumps({"type": "error", "message": str(e)}))
            elif msg.type == web.WSMsgType.ERROR:
                break
    finally:
        STATE.clients.discard(ws)
        sender_task.cancel()
    return ws


async def handle_health(request: web.Request) -> web.Response:
    if not check_auth(request):
        return web.Response(status=401, text="Unauthorized")
    return web.json_response({
        "ok": True,
        "deviceName": DEVICE_NAME,
        "iosVersion": IOS_VERSION,
        "pointWidth": STATE.point_width,
        "pointHeight": STATE.point_height,
        "frameSeq": STATE.frame_seq,
        "activeBundleId": STATE.active_bundle_id,
        "lastInputStatus": STATE.last_input_status,
        "installedApps": STATE.installed_apps,
        "uptimeSec": round(time.monotonic() - STATE.started_at, 1),
    })


async def handle_screenshot(request: web.Request) -> web.Response:
    if not check_auth(request):
        return web.Response(status=401, text="Unauthorized")
    jpeg = STATE.latest_jpeg
    if not jpeg:
        jpeg = await capture_simctl_jpeg()
    if not jpeg:
        return web.Response(status=503, text="No frame available yet")
    return web.Response(body=jpeg, content_type="image/jpeg")


async def handle_upload_ipa(request: web.Request) -> web.Response:
    if not check_auth(request):
        return web.Response(status=401, text="Unauthorized")
    STATE.last_activity = time.monotonic()

    filename = request.headers.get("X-File-Name", "uploaded.ipa")
    fd, tmp_ipa = tempfile.mkstemp(suffix=".ipa", prefix="upload_")
    os.close(fd)
    try:
        t0 = time.monotonic()
        with open(tmp_ipa, "wb") as out:
            async for chunk in request.content.iter_chunked(262144):
                out.write(chunk)

        loop = asyncio.get_running_loop()
        # Install via simctl without blocking on simctl launch; launch via WDA immediately after!
        result = await loop.run_in_executor(None, install_ipa_on_simulator, tmp_ipa, SIM_UDID, False)
        await wda_launch_app(result["bundleId"])
        result["elapsedMs"] = round((time.monotonic() - t0) * 1000.0, 1)

        entry = {"bundleId": result["bundleId"], "appName": result["appName"]}
        STATE.installed_apps = [a for a in STATE.installed_apps if a["bundleId"] != entry["bundleId"]] + [entry]
        await broadcast_json({"type": "installed", "app": result, "installedApps": STATE.installed_apps})
        return web.json_response(result)
    except Exception as e:
        return web.json_response({"ok": False, "error": str(e), "file": filename}, status=400)
    finally:
        try:
            os.remove(tmp_ipa)
        except OSError:
            pass


async def handle_shutdown(request: web.Request) -> web.Response:
    if not check_auth(request):
        return web.Response(status=401, text="Unauthorized")
    STATE.shutdown_event.set()
    return web.json_response({"ok": True, "status": "shutting_down"})


async def watchdog_loop():
    while not STATE.shutdown_event.is_set():
        now = time.monotonic()
        if (now - STATE.started_at) > MAX_SESSION_SECONDS:
            print("[bridge] Max session duration reached; shutting down cleanly.", flush=True)
            STATE.shutdown_event.set()
            break
        if not STATE.clients and (now - STATE.last_activity) > 1200:
            print("[bridge] Idle timeout with 0 clients; shutting down cleanly.", flush=True)
            STATE.shutdown_event.set()
            break
        await asyncio.sleep(5)


def load_preinstalled_apps():
    pre_file = os.environ.get("PREINSTALLED_APPS_JSON", "")
    if pre_file and os.path.isfile(pre_file):
        try:
            with open(pre_file, "r", encoding="utf-8") as f:
                STATE.installed_apps = json.load(f)
            if STATE.installed_apps:
                STATE.active_bundle_id = STATE.installed_apps[0].get("bundleId", "")
        except Exception:
            pass


async def main_async():
    load_preinstalled_apps()
    STATE.http = ClientSession()
    app = web.Application(client_max_size=512 * 1024 * 1024)
    app.router.add_get("/health", handle_health)
    app.router.add_get("/screenshot.jpg", handle_screenshot)
    app.router.add_get("/ws", handle_ws)
    app.router.add_post("/upload-ipa", handle_upload_ipa)
    app.router.add_post("/shutdown", handle_shutdown)

    runner = web.AppRunner(app, shutdown_timeout=2.0)
    await runner.setup()
    site = web.TCPSite(runner, LISTEN_HOST, LISTEN_PORT)
    await site.start()
    print(f"[bridge] Listening on http://{LISTEN_HOST}:{LISTEN_PORT}", flush=True)

    # Ensure initial foreground app is activated via WDA
    if STATE.active_bundle_id:
        try:
            await wda_launch_app(STATE.active_bundle_id)
        except Exception:
            pass

    ingest_task = asyncio.create_task(mjpeg_ingester())
    watch_task = asyncio.create_task(watchdog_loop())

    await STATE.shutdown_event.wait()
    print("[bridge] Shutting down server...", flush=True)
    ingest_task.cancel()
    watch_task.cancel()
    for ws in list(STATE.clients):
        await ws.close()
    await runner.cleanup()
    await STATE.http.close()


if __name__ == "__main__":
    try:
        asyncio.run(main_async())
    except KeyboardInterrupt:
        sys.exit(0)
