# SPDX-License-Identifier: GPL-3.0-or-later
"""Reads free space, battery level and app sizes from a headset. Read-only.

stdin:  {"udid": "...", "ids": ["bundle.id", ...]}   (no ids = free space only)
stdout: one JSON object per line: storage / battery / size / done
"""
import asyncio
import json
import sys
import time
import types

# pymobiledevice3 imports the "requests" web library for features Headroom never uses.
# An empty stand-in means no web code has to be installed. Tied to the pinned version.
sys.modules["requests"] = types.ModuleType("requests")

from pymobiledevice3.remote import native_tunnel
from pymobiledevice3.services.afc import AfcService
from pymobiledevice3.services.diagnostics import DiagnosticsService
from pymobiledevice3.services.installation_proxy import InstallationProxyService

DEADLINE = 100
WORKERS = 4


def emit(**event):
    print(json.dumps(event), flush=True)


async def charging_speed(rsd):
    """Charging current (mA), voltage (mV), full capacity (mAh) and the charger's power (mW), or nothing if the headset doesn't say."""
    try:
        async with DiagnosticsService(rsd) as diagnostics:
            power = await asyncio.wait_for(diagnostics.ioregistry(ioclass="IOPMPowerSource"), 5)
        speed = {"current": int(power["Amperage"]), "voltage": int(power["Voltage"]),
                 "capacity": int(power["AppleRawMaxCapacity"])}
        adapter = power.get("AdapterDetails") or {}
        if adapter.get("Current") and adapter.get("AdapterVoltage"):
            speed["charger"] = int(adapter["Current"]) * int(adapter["AdapterVoltage"]) // 1000
        return speed
    except Exception:
        return {}


async def attempt(udid, state):
    # The headset allows one such connection at a time, so everything shares this one.
    rsd = await asyncio.wait_for(native_tunnel.establish_native_rsd(serial=udid), 15)
    tasks = []
    try:
        if not state["storage"]:
            async with AfcService(rsd) as afc:
                info = await asyncio.wait_for(afc.get_device_info(), 10)
            emit(event="storage", total=int(info["FSTotalBytes"]), free=int(info["FSFreeBytes"]))
            state["storage"] = True

        if not state["battery"]:
            # Nice to have: never let this spoil the size readings.
            try:
                info = await asyncio.wait_for(rsd.get_value("com.apple.mobile.battery"), 5)
                battery = {"level": int(info["BatteryCurrentCapacity"]),
                           "charging": bool(info.get("BatteryIsCharging"))}
                if battery["charging"]:
                    battery.update(await charging_speed(rsd))
                emit(event="battery", **battery)
                state["battery"] = True
            except Exception:
                pass

        queue = list(state["left"])

        async def worker():
            proxy = InstallationProxyService(rsd)
            while queue:
                bundle_id = queue.pop(0)
                found = await asyncio.wait_for(proxy.lookup({
                    "BundleIDs": [bundle_id],
                    "ApplicationType": "Any",
                    "ReturnAttributes": ["CFBundleIdentifier", "StaticDiskUsage", "DynamicDiskUsage"],
                }), 25)
                state["left"].remove(bundle_id)
                value = (found or {}).get(bundle_id)
                if value:
                    emit(event="size", id=bundle_id,
                         app=value.get("StaticDiskUsage") or 0,
                         data=value.get("DynamicDiskUsage") or 0)

        tasks = [asyncio.create_task(worker()) for _ in range(WORKERS)]
        await asyncio.gather(*tasks)
    finally:
        for task in tasks:
            task.cancel()
        await asyncio.gather(*tasks, return_exceptions=True)
        try:
            await asyncio.wait_for(rsd.close(), 3)
        except Exception:
            pass


async def main():
    request = json.load(sys.stdin)
    state = {"storage": False, "battery": False, "left": list(request["ids"])}
    error = None
    started = time.monotonic()
    while time.monotonic() - started < DEADLINE:
        try:
            remaining = DEADLINE - (time.monotonic() - started)
            await asyncio.wait_for(attempt(request["udid"], state), remaining)
            error = None
            break
        except Exception as exc:
            # macOS can reclaim the connection; give it time to settle, then resume.
            error = "%s: %s" % (type(exc).__name__, exc)
            await asyncio.sleep(5)
    emit(event="done", complete=state["storage"] and not state["left"], error=error)


asyncio.run(main())
