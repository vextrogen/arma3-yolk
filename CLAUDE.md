# CLAUDE.md

Docker "yolk" (runtime image) for running an Arma 3 dedicated server under the
Pterodactyl/Pelican panel. Forked from `pelican-eggs/yolks`; the matching Egg
lives at https://github.com/pelican-eggs/games-steamcmd/tree/main/arma/arma3.
License: AGPL-3.0-or-later.

## Files

- `Dockerfile` — `debian:trixie-slim` + i386 arch, `tini` as PID 1, runs as user `container` in `/home/container`. `STOPSIGNAL SIGINT`.
- `entrypoint.sh` — container CMD. Parses mod lists, calls `/steamcmd.sh` to update, writes `.par` files, launches headless clients, then the server.
- `steamcmd.sh` — generic SteamCMD wrapper (named args, builds a `runscript.txt`, retries, greps the log for known error codes).
- `passwd.template` — rendered with `envsubst` into `$NSS_WRAPPER_PASSWD`; `libnss_wrapper` is `LD_PRELOAD`ed because Arma 3 needs the UID to resolve to a real user.
- `.github/workflows/docker-publish.yml` — builds on push/PR to `main` and `v*.*.*` tags; pushes to `ghcr.io/<owner>/<repo>` (not on PRs), cosign installed.

## Build / test

No test suite. Only checks available:

```sh
docker build -t arma3-yolk .
shellcheck entrypoint.sh steamcmd.sh
```

A real run needs the panel's env vars and a `~/steamcmd/steamcmd.sh` install (the Egg's install script provides it; the image does not).

## Runtime contract (env vars from the Egg)

`STARTUP, STEAM_USER, STEAM_PASS, SERVER_BINARY, SERVER_PORT, SERVER_PASSWORD, MOD_FILE, MODIFICATIONS, SERVERMODS, OPTIONALMODS, UPDATE_SERVER, VALIDATE_SERVER, MODS_LOWERCASE, STEAMCMD_APPID, STEAMCMD_BETAID, STEAMCMD_ATTEMPTS, HC_NUM, HC_HIDE, BASIC_URL, PARAM_NOLOGS, PARAM_AUTOINIT, PARAM_FILEPATCHING, PARAM_LOADMISSIONTOMEMORY, PARAM_LIMITFPS`

- Mod lists are `;`-separated `@<workshopID>` or `@folder` names. `MOD_FILE` is an Arma 3 Launcher HTML export.
- Missing `PARAM_NOLOGS` means an outdated Egg, so the entrypoint exits.
- Arma 3 game app ID `107410` is used for workshop downloads; the server app ID comes from `STEAMCMD_APPID`.
- Generated files: `startup_params_server.txt`, `startup_params_hc.txt` (`-par=`), and RPT logs in `~/.local/share/Arma 3/rpt/`.
- `{{VAR}}` in `STARTUP` is turned into `${VAR}` and `eval`ed.

## Workshop mod flow

1. `entrypoint.sh` merges `SERVERMODS`, `OPTIONALMODS`, `MODIFICATIONS` and `MOD_FILE` into one list. Numeric `@<id>` entries become `workshopIDs`.
2. `/steamcmd.sh` writes one `workshop_download_item 107410 <id>` per mod into a runscript. SteamCMD's own manifest decides what needs updating. Timed-out items (common for multi-GB mods) are re-run on their own up to `TIMEOUT_RETRIES` (10) times, and SteamCMD resumes each partial download. These retries don't count against `STEAMCMD_ATTEMPTS`.
3. Because of `+force_install_dir ${HOME}`, downloads land in `~/steamapps/workshop/content/107410/<id>`, **not** `~/Steam/...`. Old installs (before commit 5ab30c8) used `~/Steam/steamapps/workshop`, which is moved once on start so SteamCMD keeps its manifest.
4. On each start, `entrypoint.sh` re-creates `@<id>` as a hardlink copy (`cp -al`) and lowercases the copy. Never lowercase or move SteamCMD's source folder, or SteamCMD will re-download it.
5. `keys/` is rebuilt on every start, even with `UPDATE_SERVER=0`. Every `*.bikey` except `a3.bikey` is deleted, then keys are copied from base game/CDLC folders (`<folder>/keys/*.bikey` in the server root, e.g. `vn/`, `gm/`) and every configured mod folder (server, optional, client). Hand-placed keys not inside one of those are removed.

The Arma 3 runtime libs (`libsdl2`, `libstdc++6`, …) are commented out in the `Dockerfile` as an experiment (commit d2967ba). If the server fails to start with missing `.so` errors, check these first.

## Known bugs / gaps

1. **Exit code check is wrong** (`entrypoint.sh`, end): `$?` after `| tee` is tee's status, so use `${PIPESTATUS[0]}`. Code 130 is SIGINT, not SIGTERM as the comment says.
2. `[[ ${HC_NUM} > 0 ]]` is a string comparison. Use `(( HC_NUM > 0 ))`.
3. `RemoveDuplicates` uses `sort -u`, which **reorders** `-mod=`. Arma load order matters.
4. Stale `@<id>` folders of removed mods aren't cleaned up (their keys are, see step 5 above).
5. A SteamCMD failure only warns. Startup continues with whatever is already downloaded.
6. `steamcmd.sh` header "Arguments/Returns/Usage" block is leftover template text (`backup_file`).

## Conventions

- Bash, 4-space indent, `echo -e` with the `CYAN/GREEN/YELLOW/RED/NC` color vars, message prefixes like `[STARTUP]`, `[STARTUP_WARN]`, `[STARTUP_ERR]`, `[SteamCMD]`.
- User-facing errors tell the end user to "contact your administrator/host", because the audience is panel users, not operators.
- Never write Steam credentials to disk: they go on the `+login` CLI, not into the runscript.
