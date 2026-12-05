"""Exercise the public boot flow in a fresh, isolated Chrome profile via DevTools."""

import asyncio
import base64
import io
import json
import os
import shutil
import subprocess
import tempfile
import time
from pathlib import Path

import aiohttp
from PIL import Image, ImageStat


async def check(url, index, profile, room, capture_shaders, swan_destination):
    chrome = (
        os.environ.get("CHROME")
        or shutil.which("chrome")
        or str(
            Path(os.environ["ProgramFiles"]) / "Google/Chrome/Application/chrome.exe"
        )
    )
    proc = await asyncio.create_subprocess_exec(
        *[
            chrome,
            "--headless=new",
            "--remote-debugging-port=0",
            f"--user-data-dir={profile}",
            "--no-first-run",
            "--no-default-browser-check",
            "--use-angle=d3d11"
            if capture_shaders or swan_destination
            else "--use-angle=swiftshader",
            "--enable-unsafe-swiftshader",
            "--autoplay-policy=no-user-gesture-required",
            "--window-size=1280,800",
            "about:blank",
        ],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    try:
        async with aiohttp.ClientSession() as session:
            for _ in range(100):
                try:
                    port, _ = (profile / "DevToolsActivePort").read_text().splitlines()
                    break
                except (OSError, ValueError):
                    pass
                await asyncio.sleep(0.2)
            else:
                raise RuntimeError("Chrome did not open its test port.")
            async with session.get(f"http://127.0.0.1:{port}/json/list") as r:
                tabs = await r.json()
            tab = next(t for t in tabs if t["type"] == "page")
            async with session.ws_connect(
                tab["webSocketDebuggerUrl"], max_msg_size=16 * 1024**2
            ) as ws:
                seq = 0
                failures = []

                async def call(method, params=None):
                    nonlocal seq
                    seq += 1
                    await ws.send_json(
                        {"id": seq, "method": method, "params": params or {}}
                    )
                    while True:
                        msg = await ws.receive_json(timeout=180)
                        if msg.get("id") == seq:
                            return msg.get("result", {})
                        event = msg.get("method")
                        p = msg.get("params", {})
                        if event == "Runtime.exceptionThrown":
                            failures.append(
                                p["exceptionDetails"]
                                .get("exception", {})
                                .get("description", "JavaScript exception")
                            )
                        if event == "Runtime.consoleAPICalled":
                            message = " ".join(
                                str(a.get("value", a.get("description", "")))
                                for a in p["args"]
                            )
                            if p["type"] == "error" or "SCRIPT ERROR" in message:
                                print(message[:400], flush=True)
                            if (
                                "ERROR:" in message
                                or "Parse Error" in message
                                or "Aborted(" in message
                            ):
                                failures.append(message)

                async def evaluate(expr):
                    r = await call(
                        "Runtime.evaluate", {"expression": expr, "returnByValue": True}
                    )
                    return r["result"].get("value")

                async def scene(want, *, skipped_movie=False):
                    until = time.monotonic() + 240
                    while time.monotonic() < until:
                        state = await evaluate(
                            '({scene:document.documentElement.dataset.scene,status:document.getElementById("status")?.textContent})'
                        )
                        if (
                            skipped_movie
                            and state
                            and state.get("scene") == "storybook"
                        ):
                            raise RuntimeError(
                                "The saved campaign replayed the first-time opening."
                            )
                        if failures:
                            raise RuntimeError(failures[0])
                        if state and state.get("scene") == want:
                            print("Chrome reached " + want, flush=True)
                            return
                        await asyncio.sleep(0.5)
                    raise RuntimeError(f"Timed out waiting for {want}: {state}")

                async def key(name, code):
                    for kind in ("keyDown", "keyUp"):
                        await call(
                            "Input.dispatchKeyEvent",
                            {
                                "type": kind,
                                "key": name,
                                "code": name,
                                "windowsVirtualKeyCode": code,
                            },
                        )

                await call("Runtime.enable")
                await call("Page.enable")
                if capture_shaders:
                    script = (
                        Path(__file__)
                        .with_name("capture_shaders.js")
                        .read_text(encoding="utf8")
                    )
                    script = script.replace("__SCENE__", json.dumps(room or "hearth"))
                    await call(
                        "Page.addScriptToEvaluateOnNewDocument", {"source": script}
                    )
                await call("Page.navigate", {"url": url})
                if swan_destination:
                    await scene("elite_spring-ready")
                    for visit in ("exit", "resume"):
                        if visit == "resume":
                            await call("Page.reload", {"ignoreCache": False})
                            await scene("title")
                            await key("Enter", 13)
                        await scene(swan_destination + "-ready")
                        shot = await call("Page.captureScreenshot", {"format": "png"})
                        with Image.open(
                            io.BytesIO(base64.b64decode(shot["data"]))
                        ) as image:
                            w, h = image.size
                            center = image.crop(
                                (w // 4, h // 4, 3 * w // 4, 3 * h // 4)
                            ).convert("RGB")
                            if max(ImageStat.Stat(center).stddev) < 8:
                                raise RuntimeError(
                                    "Swan gate produced a blank room on " + visit
                                )
                        wallet = await evaluate(
                            "Object.entries(JSON.parse(localStorage.getItem('sunwise-geis.campaign.profile.v1'))).find(([k])=>k.endsWith('/campaign.cfg'))?.[1]"
                        )
                        if (
                            not wallet
                            or "cinders=15" not in wallet.splitlines()
                            or "floor_i=6" not in wallet.splitlines()
                        ):
                            raise RuntimeError(
                                "Swan reward or destination checkpoint missing on "
                                + visit
                            )
                    if failures:
                        raise RuntimeError(failures[0])
                    print(
                        "Chrome crossed the Swan Mere gate and resumed "
                        + swan_destination,
                        flush=True,
                    )
                    return
                if room:
                    await scene(room + "-ready")
                    for code in (39, 37):
                        keyname = "ArrowRight" if code == 39 else "ArrowLeft"
                        event = {
                            "key": keyname,
                            "code": keyname,
                            "windowsVirtualKeyCode": code,
                        }
                        await call(
                            "Input.dispatchKeyEvent", {"type": "keyDown", **event}
                        )
                        await asyncio.sleep(1.5)
                        await call("Input.dispatchKeyEvent", {"type": "keyUp", **event})
                    if failures:
                        raise RuntimeError(failures[0])
                    packs = await evaluate("[...roadReads].sort()")
                    return (
                        (packs, await evaluate("campaignShaderProfile"))
                        if capture_shaders
                        else packs
                    )
                await scene("title")
                if await evaluate("build.index") != index:
                    raise RuntimeError("Browser loaded a different revision.")
                await key("Enter", 13)
                await scene("storybook")
                await asyncio.sleep(1)
                await key("Escape", 27)
                await scene("hearth-ready")
                hearth_packs = await evaluate("[...hearthReads].sort()")
                shaders = (
                    await evaluate("campaignShaderProfile") if capture_shaders else None
                )
                paths = await evaluate("""(() => {
                    function walk(dir) {
                        return campaignFS.readdir(dir).filter(k=>k!=="." && k!=="..").flatMap(k=>{
                            const p=dir+"/"+k;
                            return campaignFS.isDir(campaignFS.stat(p).mode)?walk(p):[p];
                        });
                    }
                    return walk("/userfs");
                })()""")
                if not any(p.endswith("/campaign.cfg") for p in paths):
                    raise RuntimeError(
                        "Campaign checkpoint missing from the mounted browser save directory: "
                        + str(paths)
                    )
                checkpoint = next(
                    path for path in paths if path.endswith("/campaign.cfg")
                )
                # Change the wallet in this disposable profile using the same atomic
                # rename as the game. The next hearth checkpoint must preserve it.
                balance = await evaluate(
                    r"""(path => {
                    const original=campaignFS.readFile(path,{encoding:"utf8"});
                    const updated=original.replace(/^(cinders=)\d+$/m, "cinders=137");
                    if(original===updated)return false;
                    campaignFS.writeFile(path+".tmp",updated);
                    campaignFS.rename(path+".tmp",path);
                    return true;
                })("""
                    + repr(checkpoint)
                    + ")"
                )
                if not balance:
                    raise RuntimeError("The test profile has no cinder wallet.")
                await asyncio.sleep(1)
                await call("Page.reload", {"ignoreCache": True})
                await scene("title")
                await key("Enter", 13)
                await scene("hearth-ready", skipped_movie=True)
                restored = await evaluate(
                    "campaignFS.readFile(" + repr(checkpoint) + ",{encoding:'utf8'})"
                )
                if "cinders=137" not in restored.splitlines():
                    raise RuntimeError(
                        "The cinder balance changed across a browser reload."
                    )
                print(
                    "Chrome restored the hearth and the test wallet after reload.",
                    flush=True,
                )
                await asyncio.sleep(1)
                await evaluate("document.title")
                if failures:
                    raise RuntimeError(failures[0])
                return (hearth_packs, shaders) if capture_shaders else hearth_packs
    finally:
        proc.terminate()
        try:
            await asyncio.wait_for(proc.wait(), timeout=10)
        except TimeoutError:
            proc.kill()
            await proc.wait()


def verify(url, index, room=None, capture_shaders=False, swan_destination=None):
    with tempfile.TemporaryDirectory(
        prefix="sunwise-campaign-smoke-", ignore_cleanup_errors=True
    ) as folder:
        return asyncio.run(
            check(url, index, Path(folder), room, capture_shaders, swan_destination)
        )
