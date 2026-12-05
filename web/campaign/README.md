# Publishing the Sunwise Geis playtest

Run **Publish Playtest.cmd** from the full game workspace. Both game threads should save their changes in that workspace before publishing. The publisher reads the current scripts, seasonal rooms, hearth, art, dialogue, movies, and sound from disk, including uncommitted edits. During an upload it checks for newer workspace changes and rebuilds if necessary.

For a local build and browser check, run `python web/campaign/publish.py --local`. For a noninteractive publish, run `python -u web/campaign/publish.py`. Both use a fresh temporary Chrome profile. The browser checks exercise the title, first-time movie, hearth, save reload, tutorial, and a Winter room.

The build machine needs Python 3.11 or newer, the packages in `requirements.txt`, Chrome, Git, and the Godot 4.7.2 single-threaded web release template. Git Credential Manager supplies the credentials for the playtest repository. Set `CHROME` to override the browser executable and `SUNWISE_BUILD_CACHE` to override the build cache.

The playtest opens at [Sunwise Geis on GitHub Pages](https://jhffmn82.github.io/sunwise-geis-playtest/). The Pages branch serves the engine and a manifest. The campaign-assets branch holds content-addressed bundles that the game reads as needed. The browser keeps immutable bundles between sessions and preloads the artwork for reachable rooms while the current room is open. The opening film streams separately. During the local Chrome checks, the publisher records shader programs used by the hearth and tutorial. Browsers with parallel shader compilation prepare them during the title, opening film, or preceding room. Repeat publishes reuse identical bundles. The Pages update preserves the existing Git history and waits for the live link to serve and launch the verified build.

Browser saves use IndexedDB and a synchronous local-storage copy of committed profile data for this site and browser profile. Keep using the same browser and address to continue a playtest.
