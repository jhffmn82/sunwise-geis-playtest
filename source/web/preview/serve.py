"""Run the desktop campaign on loopback, or use --laptop NAME for one Tailscale peer."""
import argparse
import asyncio
from contextlib import suppress
import ipaddress
import json
import os
from pathlib import Path
import secrets
import shutil
import subprocess

from aiohttp import WSMsgType, web

HERE = Path(__file__).resolve().parent
PROJECT = HERE.parents[1] / "greybox"

def laptop_addresses(name):
    executable = shutil.which("tailscale") or Path(os.environ["ProgramFiles"]) / "Tailscale/tailscale.exe"
    status = json.loads(subprocess.check_output([executable, "status", "--json"]))
    peer, = [p for p in status["Peer"].values() if p["HostName"].casefold() == name.casefold()]
    return [next(ip for ip in device["TailscaleIPs"] if ipaddress.ip_address(ip).version == 4)
            for device in (status["Self"], peer)]


class Preview:
    def __init__(self, port, local_addresses, clients):
        self.port = port
        self.hosts = {f"{ip}:{port}" for ip in local_addresses}
        self.clients = set(clients)
        self.browser = None
        self.engine = None
        self.token = None

    async def page(self, request):
        if request.host not in self.hosts or request.remote not in self.clients:
            raise web.HTTPForbidden()
        if request.path == "/title.png":
            return web.FileResponse(HERE / "title.webp")
        return web.FileResponse(HERE / "index.html", headers={"Cache-Control": "no-store"})

    async def play(self, request):
        if (request.host not in self.hosts or request.remote not in self.clients
                or request.headers.get("Origin") != f"http://{request.host}"):
            raise web.HTTPForbidden()
        if self.browser is not None:
            raise web.HTTPConflict(text="The preview is already open.")
        ws = web.WebSocketResponse(max_msg_size=2048, compress=False)
        self.browser = ws
        proc = None
        watcher = None
        try:
            await ws.prepare(request)
            self.token = secrets.token_urlsafe(32)
            godot = os.getenv("GODOT") or shutil.which("godot") or str(
                Path.home() / "tools/godot/Godot_v4.7.2-stable_win64.exe")
            startup = subprocess.STARTUPINFO()
            startup.dwFlags |= subprocess.STARTF_USESHOWWINDOW
            startup.wShowWindow = subprocess.SW_HIDE
            proc = await asyncio.create_subprocess_exec(
                godot, "--path", str(PROJECT), "--windowed", "--resolution", "960x540",
                "--position", "-16000,-16000", "--disable-vsync", "--max-fps", "60",
                "--audio-driver", "Dummy", "--script", str(HERE / "game.gd"),
                "--", "--campaign", "--floor", "spring_walk",
                env={**os.environ, "SUNWISE_PREVIEW_TOKEN": self.token, "SUNWISE_PREVIEW_PORT": str(self.port)},
                startupinfo=startup, creationflags=subprocess.CREATE_NO_WINDOW)

            async def watch():
                await proc.wait()
                await ws.close(message=b"Game closed")

            watcher = asyncio.create_task(watch())
            async for msg in ws:
                if msg.type == WSMsgType.TEXT and self.engine is not None:
                    await self.engine.send_str(msg.data)
        finally:
            self.token = None
            if watcher:
                watcher.cancel()
            if proc and proc.returncode is None:
                with suppress(ProcessLookupError):
                    proc.terminate()
                await proc.wait()
            if self.engine is not None:
                await self.engine.close()
                self.engine = None
            self.browser = None
        return ws

    async def frames(self, request):
        if (request.remote != "127.0.0.1" or request.host != f"127.0.0.1:{self.port}"
                or not self.token or self.engine is not None
                or not secrets.compare_digest(request.headers.get("X-Preview", ""), self.token)):
            raise web.HTTPForbidden()
        ws = web.WebSocketResponse(max_msg_size=2**21)
        await ws.prepare(request)
        self.engine = ws
        browser = self.browser
        try:
            async for msg in ws:
                if browser is None or browser is not self.browser or browser.closed:
                    break
                if msg.type == WSMsgType.BINARY:
                    await browser.send_bytes(msg.data)
                elif msg.type == WSMsgType.TEXT:
                    await browser.send_str(msg.data)
        finally:
            if self.engine is ws:
                self.engine = None
        return ws


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--laptop", metavar="TAILSCALE_NAME")
    args = parser.parse_args()
    addresses = ["127.0.0.1"]
    clients = addresses.copy()
    port = 8765
    if args.laptop:
        host_ip, laptop_ip = laptop_addresses(args.laptop)
        addresses.append(host_ip)
        clients.extend([laptop_ip, host_ip])
        port = 8766
    preview = Preview(port, addresses, clients)
    app = web.Application()
    app.add_routes([web.get("/", preview.page), web.get("/title.png", preview.page), web.get("/play", preview.play),
                    web.get("/frames", preview.frames)])
    web.run_app(app, host=addresses, port=port)
