"""Build, playtest in Chrome, then deploy the current shared workspace to GitHub Pages."""

import argparse
import base64
import contextlib
import gzip
import hashlib
import io
import http.server
import json
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

import requests
from PIL import Image
from asset_plan import actor_roots, inspect_game
from build import (
    CACHE,
    HERE,
    PACKS,
    ROOT,
    SITE,
    WorkspaceChanged,
    build,
    compact,
    inputs,
    stat,
)
from smoke import verify

OWNER = "jhffmn82"
REPO = "sunwise-geis-playtest"
REMOTE = f"https://{OWNER}@github.com/{OWNER}/{REPO}.git"
LIVE = f"https://{OWNER}.github.io/{REPO}/"
ASSETS = "campaign-assets"
ENV = {**os.environ, "GIT_TERMINAL_PROMPT": "0", "GCM_INTERACTIVE": "never"}


def git(path, *args, data=None):
    return (
        subprocess.run(
            [
                "git",
                "-C",
                str(path),
                "-c",
                "credential.interactive=never",
                "-c",
                "gc.auto=0",
                "-c",
                "http.postBuffer=157286400",
                "-c",
                "http.version=HTTP/1.1",
                "-c",
                "user.name=Sunwise playtest publisher",
                "-c",
                "user.email=publisher@users.noreply.github.com",
                *args,
            ],
            input=data,
            stdout=subprocess.PIPE,
            check=True,
            env=ENV,
        )
        .stdout.decode()
        .strip()
    )


def check_destination():
    login = git(
        HERE,
        "credential",
        "fill",
        data=f"protocol=https\nhost=github.com\nusername={OWNER}\n\n".encode(),
    )
    credential = dict(line.split("=", 1) for line in login.splitlines())
    with requests.Session() as api:
        api.headers["Authorization"] = "Bearer " + credential["password"]
        identity = api.get("https://api.github.com/user", timeout=20)
        identity.raise_for_status()
        if identity.json()["login"].lower() != OWNER:
            raise RuntimeError("Git credentials do not belong to the playtest owner.")
        pages = api.get(
            f"https://api.github.com/repos/{OWNER}/{REPO}/pages", timeout=20
        )
        pages.raise_for_status()
        if pages.json()["source"] != {"branch": "main", "path": "/"}:
            raise RuntimeError("The playtest Pages publishing source changed.")


def open_branch(work, branch):
    git(work, "init", "-q")
    git(work, "remote", "add", "origin", REMOTE)
    ref = git(work, "ls-remote", "--heads", "origin", "refs/heads/" + branch)
    if not ref:
        return None
    git(work, "fetch", "-q", "--filter=blob:none", "--depth=1", "origin", branch)
    parent = git(work, "rev-parse", "FETCH_HEAD")
    git(work, "read-tree", parent)
    return parent


def commit_files(work, branch, parent, files):
    entries = []
    for name, path in files:
        obj = git(
            work,
            "-c",
            "core.compression=1",
            "hash-object",
            "-w",
            "--no-filters",
            "--",
            str(path),
        )
        entries.append(f"100644 {obj}\t{name}\n")
    git(work, "update-index", "--index-info", data="".join(entries).encode())
    tree = git(work, "write-tree", "--missing-ok")
    if parent and tree == git(work, "rev-parse", parent + "^{tree}"):
        return parent
    commit = git(
        work,
        "commit-tree",
        tree,
        *(["-p", parent] if parent else []),
        "-m",
        "Publish current campaign " + branch,
    )
    git(work, "push", "-q", "origin", commit + ":refs/heads/" + branch)
    return commit


def upload_assets(packs):
    # Keep the same shallow checkout for several pushes. Limit each request and
    # resume from the remote tree when an upload disconnects or another publisher wins.
    expected = {}
    for name in packs:
        path = PACKS / name
        git_hash = hashlib.sha1(f"blob {path.stat().st_size}\0".encode())
        content_hash = hashlib.sha256()
        with path.open("rb") as stream:
            for block in iter(lambda: stream.read(1024 * 1024), b""):
                git_hash.update(block)
                content_hash.update(block)
        if content_hash.hexdigest()[:32] + ".bin" != name:
            raise ValueError("Damaged game asset " + name)
        expected["packs/" + name] = git_hash.hexdigest()
    attempts = 0
    while True:
        try:
            with tempfile.TemporaryDirectory(prefix="sunwise-asset-push-") as tmp:
                work = Path(tmp)
                parent = open_branch(work, ASSETS)
                existing = {}
                for record in git(work, "ls-files", "--stage").splitlines():
                    metadata, path = record.split("\t", 1)
                    existing[path] = metadata.split()[1]
                missing = [
                    name
                    for name in packs
                    if existing.get("packs/" + name) != expected["packs/" + name]
                ]
                pushed_bytes = 0
                while missing and pushed_bytes < 500 * 1024**2:
                    batch = []
                    size = 0
                    while missing and size < 64 * 1024**2:
                        name = missing.pop()
                        path = PACKS / name
                        batch.append(("packs/" + name, path))
                        size += path.stat().st_size
                    parent = commit_files(work, ASSETS, parent, batch)
                    attempts = 0
                    pushed_bytes += size
                    print(
                        f"Published {len(batch)} asset packs. {len(missing)} to go.",
                        flush=True,
                    )
                if not missing:
                    return parent
        except subprocess.CalledProcessError:
            attempts += 1
            if attempts >= 4:
                raise
            time.sleep(2**attempts)


def entry(index, assets, hearth_packs=None, roads=None, shaders=None):
    filenames = (
        "godot.js",
        "godot.wasm",
        "godot.audio.worklet.js",
        "godot.audio.position.worklet.js",
    )
    digest = hashlib.sha256()
    for filename in filenames:
        with (SITE / filename).open("rb") as stream:
            digest.update(hashlib.file_digest(stream, "sha256").digest())
    directory = "engine/" + digest.hexdigest()[:20]
    (SITE / directory).mkdir(parents=True, exist_ok=True)
    for filename in filenames:
        target = SITE / directory / filename
        if not target.exists():
            shutil.copyfile(SITE / filename, target)
    config = {"index": index, "assets": assets, "engine": directory + "/godot"}
    shader_files = {}
    for scene, shader_data in (shaders or {}).items():
        if not shader_data or not shader_data["programs"]:
            continue
        data = gzip.compress(compact(shader_data), mtime=0)
        name = "shaders-" + hashlib.sha256(data).hexdigest()[:20] + ".json.gz"
        (SITE / name).write_bytes(data)
        shader_files[scene] = name
    if shader_files:
        config["shaders"] = shader_files
    if roads:
        config["road"] = roads
    if hearth_packs:
        config["hearth"] = hearth_packs
    title = io.BytesIO()
    with Image.open(ROOT / "title/screen/title-screen.png") as image:
        image.thumbnail((960,540),Image.Resampling.LANCZOS)
        image.save(title,"WEBP",quality=83,method=2)
    html = (
        (HERE / "shell.html")
        .read_text(encoding="utf8")
        .replace(
            "__ROOM_PRELOAD_JS__", (HERE / "room_preload.js").read_text(encoding="utf8")
        )
        .replace("__BUILD__", compact(config).decode())
        .replace("__TITLE_PAINT__", base64.b64encode(title.getvalue()).decode())
        .replace("__ENGINE_JS__", config["engine"] + ".js")
    )
    (SITE / "index.html").write_text(html, encoding="utf8")
    (SITE / ".nojekyll").touch()
    return [
        *(directory + "/" + filename for filename in filenames),
        *shader_files.values(),
        json.loads(gzip.decompress((SITE / index).read_bytes()))["movie"],
    ]


def swan_test_page(html, alternate):
    driver = (HERE / "swan_test.gd").read_text(encoding="utf8")
    args = ["--", "--floor", "spring_walk", "--room", "6", "--alt", str(alternate)]
    setup = """
    const exitState=window.campaignExitState;
    const selectExit=window.selectCampaignExit;
    window.selectCampaignExit=(...args)=>{
      const id=selectExit(...args);
      if(document.documentElement.dataset.scene==="elite_spring-ready" && !window.testGate){
        window.testGate={id,until:performance.now()+450,held:false};
      }
      return id;
    };
    window.campaignExitState=id=>{
      if(window.testGate?.id===id && performance.now()<testGate.until){
        if(document.documentElement.dataset.scene!=="elite_spring-ready" ||
           getComputedStyle(document.querySelector("canvas")).visibility==="hidden" || statusBox.textContent)
          throw Error("The swan room disappeared during a delayed gate.");
        testGate.held=true;
        return 0;
      }
      return exitState(id);
    };
    const first = !sessionStorage.getItem("swan-test-started");
    if(first){
      sessionStorage.setItem("swan-test-started","1");
      const root="/campaign/greybox/";
      campaignFS.writeFile(root+"swan_test.gd",__DRIVER__);
      const path=root+"scripts/main.gd", original=campaignFS.readFile(path,{encoding:"utf8"});
      const marker='JavaScriptBridge.get_interface("window").campaignRoadReady(level_name)';
      const patched=original.replace("opts = _parse_args()",__START__).replace(marker,__FIGHT__);
      const bytes=new TextEncoder().encode(patched), node=campaignFS.lookupPath(path).node;
      node.usedBytes=bytes.length;
      node.stream_ops={...node.stream_ops,read(stream,dest,start,count,pos){
        const n=Math.max(0,Math.min(count,bytes.length-pos));
        dest.set(bytes.subarray(pos,pos+n),start);return n;
      }};
    }
    await engine.start({args:first?__ARGS__:[]});
    """
    marker = 'JavaScriptBridge.get_interface("window").campaignRoadReady(level_name)'
    start = 'opts = _parse_args()\n\tpreload("res://swan_test.gd").start_campaign()\n\topening_started = true'
    fight = (
        marker
        + '\n\tif level_name == "elite_spring":\n\t\tpreload("res://swan_test.gd").fight.call_deferred(self)'
    )
    for token, value in [
        ("__DRIVER__", driver),
        ("__START__", start),
        ("__FIGHT__", fight),
        ("__ARGS__", args),
    ]:
        setup = setup.replace(token, json.dumps(value))
    return html.replace("await engine.start({args:[]});", setup)


@contextlib.contextmanager
def serve(room=None, swan_alt=None):
    class Handler(http.server.SimpleHTTPRequestHandler):
        def __init__(self, *args, **kwargs):
            super().__init__(*args, directory=str(SITE), **kwargs)

        def do_GET(self):
            if (room or swan_alt) and self.path == "/":
                text = (SITE / "index.html").read_text(encoding="utf8")
                args = json.dumps(["--", "--level", room])
                data = (
                    swan_test_page(text, swan_alt).encode()
                    if swan_alt
                    else text.replace(
                        "engine.start({args:[]})", "engine.start({args:" + args + "})"
                    ).encode()
                )
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
                return
            super().do_GET()

        def copyfile(self, source, outputfile):
            try:
                super().copyfile(source, outputfile)
            except (ConnectionResetError, ConnectionAbortedError, BrokenPipeError):
                # Skipping the movie cancels Chrome's open video request.
                pass

        def log_message(self, *args):
            pass

        def translate_path(self, path):
            if path.startswith("/packs/"):
                return str(PACKS / Path(path).name)
            return super().translate_path(path)

    class Server(http.server.ThreadingHTTPServer):
        request_queue_size = 64

    with Server(("127.0.0.1", 0), Handler) as server:
        t = threading.Thread(target=server.serve_forever, daemon=True)
        t.start()
        try:
            yield f"http://127.0.0.1:{server.server_port}/"
        finally:
            server.shutdown()
            t.join()


def publisher_sources():
    return {p.name: p.stat().st_mtime_ns for p in HERE.iterdir()
            if p.suffix in {".py", ".gd", ".js", ".html"}}


def run(local):
    publisher_version = publisher_sources()
    if not local:
        check_destination()
    source_snapshot = {p: stat(p) for p in inputs()}
    catalog = inspect_game()
    roots = actor_roots(catalog)
    snapshot = {p: stat(p) for p in inputs(roots)}
    if any(snapshot.get(p) != stamp for p, stamp in source_snapshot.items()):
        raise WorkspaceChanged("Game files changed during asset inspection.")
    index, packs = build(catalog)
    entry(index, "packs/")
    shaders = {}
    with serve() as url:
        hearth_packs, shaders["hearth"] = verify(url, index, capture_shaders=True)
    roads = {}
    for room in ("tutorial", "winter_01"):
        with serve(room) as url:
            if room == "tutorial":
                roads[room], shaders["road"] = verify(
                    url, index, room, capture_shaders=True
                )
            else:
                roads[room] = verify(url, index, room)
    roads["common"] = sorted(
        set.intersection(*(set(group) for group in roads.values()))
    )
    entry(index, "packs/", hearth_packs, roads, shaders)
    for alternate, destination in enumerate(("spring_04", "b1_ledges"), 1):
        with serve(swan_alt=alternate) as url:
            verify(url, index, swan_destination=destination)
    if local:
        print("Local campaign verified.")
        return
    upload_assets(packs)
    base = f"https://raw.githubusercontent.com/{OWNER}/{REPO}/{ASSETS}/packs/"
    files = [
        *entry(index, base, hearth_packs, roads, shaders),
        index,
        "index.html",
        ".nojekyll",
    ]
    with tempfile.TemporaryDirectory(prefix="sunwise-pages-push-") as tmp:
        work = Path(tmp)
        parent = open_branch(work, "main")
        if not parent:
            raise RuntimeError("Existing playtest branch is missing.")
        if publisher_version != publisher_sources() or snapshot != {p: stat(p) for p in inputs(roots)}:
            raise WorkspaceChanged(
                "Game files changed during staging. Rebuilding the updated workspace."
            )
        release_files = [(n, SITE / n) for n in files]
        for name in (
            "build.py",
            "publish.py",
            "smoke.py",
            "web_loading.gd",
            "web_image.gd",
            "web_poses.gd",
            "poses.py",
            "inspect_assets.gd",
            "asset_plan.py",
            "test_asset_plan.py",
            "swan_sheets.py",
            "swan_test.gd",
            "web_swans.gd",
            "web_enemy_art.gd",
            "web_rooms.gd",
            "room_preload.js",
            "capture_shaders.js",
            "shell.html",
            "README.md",
            "requirements.txt",
        ):
            release_files.append(("web/campaign/" + name, HERE / name))
        release_files.append(("Publish Playtest.cmd", ROOT / "Publish Playtest.cmd"))
        commit = commit_files(work, "main", parent, release_files)
    print("Waiting for GitHub Pages deployment " + commit[:12], flush=True)
    for _ in range(90):
        try:
            response = requests.get(
                LIVE, params={"deploy": commit, "poll": time.time_ns()}, timeout=15
            )
            if response.ok and response.content == (SITE / "index.html").read_bytes():
                verify(LIVE + "?build=" + commit, index)
                print("Published and verified " + LIVE + " at " + commit, flush=True)
                return
        except requests.RequestException:
            pass
        time.sleep(5)
    raise RuntimeError(
        "Git accepted the build but Pages has not served that revision yet."
    )


if __name__ == "__main__":
    import msvcrt

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--local", action="store_true", help="build and check without publishing"
    )
    args = parser.parse_args()
    CACHE.mkdir(parents=True, exist_ok=True)
    loaded_sources = publisher_sources()
    with (CACHE / "publish.lock").open("a+b") as lock:
        lock.seek(0)
        msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
        while True:
            try:
                run(args.local)
                break
            except WorkspaceChanged as error:
                print(error, flush=True)
                if publisher_sources() != loaded_sources:
                    break
                time.sleep(2)
    if publisher_sources() != loaded_sources:
        os.execv(sys.executable, [sys.executable, "-u", *sys.argv])
