# minecraft-java-hosting

All Minecraft Java servers on one Docker host, managed as one Docker Compose
project ([`compose.yaml`](compose.yaml)) using the
[`itzg/minecraft-server`](https://github.com/itzg/docker-minecraft-server) image.

## Servers

Listed in start order (see [Staggered start](#staggered-start)).

| Service                 | Host port | Type                      | Mode      |
| ----------------------- | --------- | ------------------------- | --------- |
| `minecraft-przetrwanie` | 25565     | Vanilla                   | survival  |
| `minecraft-kreatywny`   | 25566     | Vanilla                   | creative  |
| `redstone`              | 25570     | Vanilla                   | creative  |
| `pvp`                   | 25581     | Vanilla, PvP on           | survival  |
| `cobblemon-przetrwanie` | 25567     | Fabric 1.21.1 + Cobblemon | survival  |
| `cobblemon-kreatywny`   | 25568     | Fabric 1.21.1 + Cobblemon | creative  |
| `mysterious-island`     | 25569     | Vanilla 1.21.4, map       | adventure |
| `harry-potter`          | 25571     | Vanilla, map              | adventure |
| `mapa-swiata`           | 25572     | Vanilla, map              | creative  |

Monsters do not spawn on `minecraft-kreatywny` and `redstone` (see [Game rules](#game-rules)).

## Layout on the host

```
~/minecraft-java-hosting/      # compose.yaml, scripts/, systemd/ (synced by scripts/deploy.sh)
~/minecraft-data/<service>/    # each server's /data volume (worlds, configs, mods)
```

The data root can be overridden with `DATA_ROOT` (e.g. in a `.env` file next to `compose.yaml`
on the host; deploys leave it alone).

## Deploying changes (from your machine)

Local settings live in `.env`, which is gitignored and loaded by [direnv](https://direnv.net/)
through `.envrc`. Set it up once:

```sh
cp .env.example .env   # set DEPLOY_HOST=user@host
direnv allow
```

```sh
scripts/deploy.sh --dry-run    # validate, show compose.yaml diff, change nothing
scripts/deploy.sh              # sync compose.yaml, scripts/, systemd/; servers untouched
scripts/deploy.sh --apply      # sync, then `docker compose up -d` (recreates changed servers)
scripts/deploy.sh --upgrade    # sync, then upgrade all servers (below)
```

The target is `DEPLOY_HOST` (required) and `DEPLOY_DIR` (default `minecraft-java-hosting` in the
remote user's home). The host has no GitHub access, so this is how files get there.

## Upgrading servers

`scripts/upgrade.sh` (on the host) or `scripts/deploy.sh --upgrade` (from your machine):

1. refuses if any player is online (override with `--force`)
2. `docker compose stop`
3. `docker compose pull`; if this fails the servers still come back on their old images
4. `docker compose up -d --wait`, which starts servers one by one and waits until they are healthy

Vanilla servers have no pinned `VERSION`, so they also pick up the newest Minecraft release on start.
The Cobblemon servers stay on `1.21.1` and `mysterious-island` on `1.21.4`, the version its map was saved in.

## Staggered start

Starting nine JVMs at once overloads the host, so servers start one at a time:

- **`docker compose up -d`**: each service `depends_on` the previous one with
  `condition: service_healthy`, so it starts only after the previous server is up. `required: false`
  means a server that crashes or never becomes healthy only delays the chain (by up to ~6 min).
  Health is probed every 5s during startup, so a healthy server unblocks the next one quickly.
- **Host boot**: the Docker daemon would restart all `unless-stopped` containers at once. The
  [`systemd/minecraft@.service`](systemd/minecraft@.service) template unit stops the stack on shutdown
  (so Docker does not auto-start it) and runs `docker compose up -d` at boot. The instance name is the
  user that owns `~/minecraft-java-hosting`. Install once on the host, as that user:

  ```sh
  sudo cp ~/minecraft-java-hosting/systemd/minecraft@.service /etc/systemd/system/
  sudo systemctl daemon-reload && sudo systemctl enable "minecraft@$USER.service"
  ```

  After a power loss (no clean shutdown) Docker may still start them all together.

Because of the chain, `docker compose up -d pvp` also starts every server before `pvp`.
Use `--no-deps` to start one server only.

## Day-to-day

Run from `~/minecraft-java-hosting` on the host:

```sh
docker compose ps                         # status + health
docker compose logs -f redstone           # follow logs
docker compose exec pvp rcon-cli          # server console
docker compose exec pvp rcon-cli list     # who is online
docker compose restart pvp                # restart one server
docker compose stop pvp                   # stop one server (world is saved)
docker compose up -d --no-deps pvp        # start one server
docker compose down                       # stop and remove all containers (data is kept)
```

Servers restart automatically after a crash (`restart: unless-stopped`).

## Tuning

Shared settings live in the `x-server`, `x-env` and `x-autopause` anchors in `compose.yaml`. Most of the
time only one or two servers have players, so idle servers are kept cheap:

- **Memory**: heaps start small and grow (`INIT_MEMORY`/`MAX_MEMORY`: vanilla 512M→2G, Cobblemon 1G→5G)
  instead of reserving the max up front. All servers use Aikar's JVM flags, but with
  `-XX:-AlwaysPreTouch` so the whole heap is not pinned in RAM at boot, and
  `-XX:G1PeriodicGCInterval=300000` so idle servers hand unused heap back to the OS, down to
  `INIT_MEMORY`. If a server logs `OutOfMemoryError`, raise its `MAX_MEMORY`.
- **Idle CPU**: Minecraft 1.21.2 and newer stop ticking by themselves 60 s after the last player
  leaves (`pause-when-empty-seconds`), so idle vanilla servers use almost no CPU. The Cobblemon servers
  run 1.21.1, so they use the image's [auto-pause](https://docker-minecraft-server.readthedocs.io/en/latest/misc/autopause-autostop/autopause/)
  instead: 10 min after the last player leaves (10 min after start if nobody joins) the image saves the
  world and freezes the Java process. While frozen the server uses no CPU and the kernel can swap its
  memory out when other servers need RAM. A player connecting, or an RCON command such as `rcon-cli list`,
  wakes it within a few seconds; the first join may take a little longer. `docker compose ps` shows a
  frozen server as healthy, and `/data/.paused` exists while it is frozen.
- **Shutdown**: 90 s (vanilla) / 2 min (Cobblemon) to save before Docker kills the container; the image
  itself waits up to 60 s for the save. A frozen Cobblemon server cannot react to the stop command, so it
  is killed after that wait; its world was saved when it froze.
- **Logs**: Docker logs rotate at 10 MB × 3 files per server.

## Game rules

Since Minecraft 1.21.9 some settings are per-world game rules, not `server.properties` keys:
`spawn-monsters` became `spawn_monsters`, `pvp` became `pvp`, `allow-nether` became
`allow_entering_nether_using_portals` and `enable-command-block` became `command_blocks_work`.
The image still writes `SPAWN_MONSTERS`, `PVP`, etc. to `server.properties`, which the vanilla servers
ignore. Set game rules with `RCON_CMDS_STARTUP` instead; the image runs these commands over RCON on every
start, once the server is listening:

```yaml
RCON_CMDS_STARTUP: |-
  gamerule spawn_monsters false
```

Each line is one console command, so a `#` comment inside the block would be sent to the server. Check
the live value with `docker compose exec redstone rcon-cli gamerule spawn_monsters`. Before relying on
another `server.properties` env var on the vanilla servers, check that the key still exists in the
[server.properties reference](https://minecraft.wiki/w/Server.properties). The Cobblemon servers run
1.21.1 and `mysterious-island` runs 1.21.4, so for them those settings are still `server.properties` keys.

Turning `spawn_monsters` off stops new spawns only. Hostile mobs already in the world despawn once no
player is near, except named mobs and mobs holding picked-up items, which have to be killed.

## Map servers

Three servers run a downloaded map instead of a generated world. `mysterious-island` and `harry-potter`
are in adventure mode: players can use buttons, doors and levers but not break or place blocks.

| Service             | Map                                                                                                           | Saved in |
| ------------------- | ------------------------------------------------------------------------------------------------------------- | -------- |
| `mysterious-island` | [The Mysterious Island](https://www.curseforge.com/minecraft/worlds/the-mysterious-island) by Daniel_Boone_MC | 1.21.4   |
| `harry-potter`      | [The World of Harry Potter](https://www.curseforge.com/minecraft/worlds/the-world-of-harry-potter)            | 1.8      |
| `mapa-swiata`       | [Earth Map World](https://www.curseforge.com/minecraft/worlds/earth-map-world)                                | 1.19.2   |

`WORLD` names the map zip: a URL or a path inside the container. On first start the image fetches it and
unpacks it into `/data/<service>` (`LEVEL`); after that `WORLD` is ignored. To start a map over, stop the
server and delete the world dir; the next start unpacks the map again.

- **`mysterious-island`**: `WORLD` is the direct CurseForge CDN link to the map zip (file 6031578, the
  "cheat" variant; cheats make no difference on a server), downloaded on first start (406 MB).
  `VERSION` is pinned to `1.21.4`, the version the map was saved in (`level.dat` DataVersion 4189): a
  server older than the world refuses to load it. To switch to another file of the map, change both
  `WORLD` and `VERSION`. If the map turns out to need mining or building, set `MODE: "0"`.
- **`harry-potter`** is a build to explore (Hogwarts and its surroundings), not a quest map. `WORLD` is
  the CurseForge CDN link to version 7 of the map (file 2252040), downloaded on first start (92 MB). It
  runs on the newest release like the other vanilla servers, on peaceful. The game upgrades the 1.8 chunks the first time a player
  loads them, so the first walk through a new area can lag, and blocks or command blocks from 1.8 that no
  longer exist may be missing.
- **`mapa-swiata`** ("Mapa Świata") is the Earth as a Minecraft world. `WORLD` is the CurseForge CDN link
  to the map (file 5508877), downloaded on first start (146 MB). It is in creative, the map's own default,
  so players can fly across it and build on it, on peaceful. It runs on the newest release; the 1.19.2
  chunks are upgraded as players load them. The map is 5120 × 2048 blocks around 0,0 with empty void
  beyond; a 5120-block world border (set on every start) keeps players over the map east-west.

## Adding a server

1. Add a service to `compose.yaml` (copy an existing one; `<<: *server` pulls in shared settings).
2. Pick an unused host port, mount `${DATA_ROOT:-~/minecraft-data}/<service>:/data`, and add it to
   the end of the start chain (`depends_on: {<last-service>: *after}`).
3. `scripts/check-compose.sh` catches duplicate ports / data dirs; then `scripts/deploy.sh --apply`.

## Migrating from the old per-directory layout

Before this repo every server had its own `~/<server>/docker-compose.yml` and `~/<server>/data`.
[`scripts/migrate-data.sh`](scripts/migrate-data.sh) stops each old stack, moves its data to
`~/minecraft-data/<server>` and parks the old compose dir in `~/minecraft-legacy/`.

The Cobblemon servers used to be spelled `coblemon-*`. The script moves their data from the old
`~/coblemon-*` dirs to `~/minecraft-data/cobblemon-*`. If the host was already migrated under the old
spelling (`~/minecraft-data/coblemon-*`), it stops and removes those containers and renames the data dirs;
without that, `docker compose up -d` would start the Cobblemon servers on new, empty worlds.

Sync the new files with `scripts/deploy.sh` (no `--apply`) first, then on the host:

```sh
cd ~/minecraft-java-hosting
scripts/migrate-data.sh --dry-run   # print what would happen
scripts/migrate-data.sh             # do it
docker compose up -d && docker compose ps
```

## CI and tests

`.github/workflows/ci.yml` runs on every PR and push to `main`:

- `yamllint --strict` (config in `.yamllint.yaml`)
- `actionlint` for workflow files
- `shellcheck` for `scripts/*.sh` and the test stubs
- `scripts/check-compose.sh`: `docker compose config` plus duplicate host port / data dir checks
- [bats](https://github.com/bats-core/bats-core) tests in `tests/` for `deploy.sh`, `upgrade.sh` and
  `migrate-data.sh`. `ssh` and `docker` are stubbed; rsync and the data moves run for real in a temp
  dir. Run locally with `npx bats@1.11.0 tests`.
