# minecraft-java-hosting

All Minecraft Java servers on one Docker host, managed as one Docker Compose
project ([`compose.yaml`](compose.yaml)) using the
[`itzg/minecraft-server`](https://github.com/itzg/docker-minecraft-server) image.

## Servers

Listed in start order (see [Starting the stack](#starting-the-stack)). All of them run on demand: the host ports
belong to the `lazymc` proxy, which starts a server when a player joins and stops it again once nobody has
played on it for a while (see [On-demand servers](#on-demand-servers)).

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
scripts/deploy.sh --apply      # sync, then scripts/up.sh (always kicks everyone, even with no changes)
scripts/deploy.sh --upgrade    # sync, then upgrade all servers (below)
```

The target is `DEPLOY_HOST` (required) and `DEPLOY_DIR` (default `minecraft-java-hosting` in the
remote user's home). The host has no GitHub access, so this is how files get there.

## Upgrading servers

`scripts/upgrade.sh` (on the host) or `scripts/deploy.sh --upgrade` (from your machine):

1. refuses if any player is online (override with `--force`)
2. `docker compose stop`
3. `docker compose pull`; if this fails the servers still come back on their old images
4. `scripts/up.sh`, which starts the servers one by one, waits until they are healthy, then puts them to
   sleep and starts the proxy (see [Starting the stack](#starting-the-stack))

Vanilla servers have no pinned `VERSION`, so they also pick up the newest Minecraft release on start.
The Cobblemon servers stay on `1.21.1` and `mysterious-island` on `1.21.4`, the version its map was saved in.

## Starting the stack

Start everything with [`scripts/up.sh`](scripts/up.sh) (`scripts/deploy.sh --apply` runs it on the host):

1. stop the `lazymc` proxy, which stops every server behind it (this kicks everyone)
2. start the servers one by one and wait until they are healthy: this checks that every server still
   boots, and runs first-start downloads (maps, mods) before anyone joins
3. stop the servers again
4. start the proxy and its Docker API filter (`docker-api`); from now on a server starts when a player
   joins it

It exits 2 if the proxy is up but some servers failed (didn't become healthy, couldn't be stopped, or
never started; the error says which), and 1 if the proxy itself did not come up.

A plain `docker compose up -d` does the same in one go when nothing is running: the proxy is last in the
start chain, and when it starts it stops every server. But when the proxy is already running, compose
starts the sleeping servers behind its back, and lazymc (0.2.11) then either never puts them to sleep or
stops them right away. So after any `docker compose up` or `start` of servers, run `scripts/up.sh` or
`docker compose restart lazymc`.

Starting nine JVMs at once overloads the host, so servers start one at a time:

- **Start chain**: each server `depends_on` the previous one with `condition: service_healthy`, so it
  starts only after the previous one is up. `required: false` means a server that crashes or never
  becomes healthy only delays the chain (by up to ~6 min). Health is probed every 5s during startup, so a
  healthy server unblocks the next one quickly.
- **Host boot**: the [`systemd/minecraft@.service`](systemd/minecraft@.service) template unit stops the
  stack on shutdown (so Docker does not auto-start the proxy) and runs `scripts/up.sh` at boot. The
  instance name is the user that owns `~/minecraft-java-hosting`. Install once on the host, as that user:

  ```sh
  sudo cp ~/minecraft-java-hosting/systemd/minecraft@.service /etc/systemd/system/
  sudo systemctl daemon-reload && sudo systemctl enable "minecraft@$USER.service"
  ```

  After a power loss (no clean shutdown) Docker starts only the proxy (the servers have no restart
  policy). It stops nothing, since nothing else runs, and the servers sleep until a player joins.

## On-demand servers

Usually only one or two servers have players, so servers run only while someone plays on them. The
[lazymc-docker-proxy](https://github.com/joesturge/lazymc-docker-proxy) container (`lazymc`) publishes
every server's host port and forwards players to the server:

- **Sleep**: 15 min after the last player leaves (30 min for Cobblemon, which starts slowly) the proxy
  stops the server's container (`docker stop`, so the world is saved). A sleeping server uses no CPU or
  RAM; `docker compose ps -a` shows it as exited, and the multiplayer screen shows
  "Serwer śpi. Dołącz, żeby go obudzić." Until a server has been woken once since the proxy started, that
  screen shows lazymc's default version (1.20.3) for it; joining works anyway.
- **Wake**: joining a sleeping server starts it; just opening the multiplayer screen does not. The proxy
  holds the player for up to 25 s and lets them in if the server is up by then. Otherwise it kicks them
  with "Serwer się uruchamia. Spróbuj ponownie za minutę." and they join again a bit later. Cobblemon
  takes longer than 25 s to start, so its first join is always that kick. A crashed server stays down
  until the next player joins.
- **Only joins wake servers**: start servers through the proxy, not with `docker compose start`/`up`
  (see [Starting the stack](#starting-the-stack)). To use a sleeping server's console, join it first.
- **Proxy restarts**: the proxy reads the servers' `lazymc.*` labels (in the `x-lazymc` anchor and on
  each server) only when it starts, and it stops every server when it starts. After changing labels run
  `docker compose restart lazymc` (or `scripts/deploy.sh --apply`), which kicks everyone and puts all
  servers to sleep.
- **Delay after a manual stop**: after `docker compose stop pvp` the proxy needs up to ~30 s to notice;
  a join in that window fails once.
- **Fixed addresses**: the proxy keeps the address it was configured with, so every server has a fixed
  IP on the `servers` network (172.30.0.0/24) and `lazymc.server.address` points at it.
- **Player IPs**: servers see every player as coming from the proxy (172.30.0.2); the real addresses are
  in `docker compose logs lazymc`. Ban by name (`ban <player>`). Never run `ban-ip`: the server only
  sees the proxy's address, so it either bans nobody or, for `ban-ip <player>`, locks everyone out.
- **Docker access**: the proxy reaches Docker only through `docker-api`, a
  [CetusGuard](https://github.com/hectorm/cetusguard) filter that allows exactly the requests the proxy
  sends: list the containers labelled for lazymc, and start or stop a container by its full ID. Everything
  else is denied (other listings, creating containers, exec, images, volumes). Only the proxy can reach
  it: the `docker-api` network is internal. So a bug in the proxy, which parses traffic from every
  player, cannot be turned into root on the host or into control of other containers. The proxy also
  runs with a read-only root filesystem and no Linux capabilities, and no server data is mounted into it
  (`server.properties` holds the RCON password). Both images are pinned by digest, so `upgrade.sh` does
  not move them. When bumping the proxy, check its requests still pass (`docker compose logs docker-api`
  shows each denied request).
- **Proxy and filter start order**: when the host boots after a power loss, Docker may start the proxy
  before `docker-api`. The proxy then crashes and restarts until the filter is up (a few seconds).

`docker compose logs -f lazymc` shows when servers wake and sleep.

## Day-to-day

Run from `~/minecraft-java-hosting` on the host:

```sh
docker compose ps -a                      # status + health; sleeping servers show as exited
docker compose logs -f lazymc             # wake and sleep events
docker compose logs -f redstone           # follow logs
docker compose exec pvp rcon-cli          # server console (only while awake)
docker compose exec pvp rcon-cli list     # who is online
docker compose stop pvp                   # put one server to sleep now (world is saved)
docker compose restart lazymc             # kick everyone, put all servers to sleep
scripts/up.sh                             # restart everything (see Starting the stack)
docker compose down                       # stop and remove all containers (data is kept)
```

## Tuning

Shared settings live in the `x-server`, `x-env` and `x-lazymc` anchors in `compose.yaml`. Idle servers
sleep (see [On-demand servers](#on-demand-servers)); while they are up they are kept cheap:

- **Memory**: heaps start small and grow (`INIT_MEMORY`/`MAX_MEMORY`: vanilla 512M→2G, Cobblemon 1G→5G)
  instead of reserving the max up front. All servers use Aikar's JVM flags, but with
  `-XX:-AlwaysPreTouch` so the whole heap is not pinned in RAM at boot, and
  `-XX:G1PeriodicGCInterval=300000` so idle servers hand unused heap back to the OS, down to
  `INIT_MEMORY`. If a server logs `OutOfMemoryError`, raise its `MAX_MEMORY`.
- **Idle CPU**: until the proxy puts it to sleep, an empty vanilla server on Minecraft 1.21.2 or newer
  stops ticking by itself 60 s after the last player leaves (`pause-when-empty-seconds`). The Cobblemon
  servers run 1.21.1 and keep ticking until they sleep.
- **Shutdown**: 90 s (vanilla) / 2 min (Cobblemon) to save before Docker kills the container; the image
  itself waits up to 60 s for the save.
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
  longer exist may be missing. The chunk with the world spawn (223 63 -2230) is force-loaded on every
  start (`forceload add` in `RCON_CMDS_STARTUP`): on 26.x, a player who joins in adventure mode is placed
  without that chunk being loaded first. In an unloaded chunk there are no blocks to stand on, so the
  player lands at the bottom of the world, inside the bedrock and deepslate that the upgrade added below
  the old map, and cannot dig out. If the world spawn moves, move the `forceload` too.
- **`mapa-swiata`** ("Mapa Świata") is the Earth as a Minecraft world. `WORLD` is the CurseForge CDN link
  to the map (file 5508877), downloaded on first start (146 MB). It is in creative, the map's own default,
  so players can fly across it and build on it, on peaceful. It runs on the newest release; the 1.19.2
  chunks are upgraded as players load them. The map is 5120 × 2048 blocks around 0,0 with empty void
  beyond; a 5120-block world border (set on every start) keeps players over the map east-west.

## Adding a server

1. Add a service to `compose.yaml` (copy an existing one; `<<: *server` pulls in shared settings).
2. Mount `${DATA_ROOT:-~/minecraft-data}/<service>:/data` and add it to the end of the start chain
   (`depends_on: {<last-service>: *after}`).
3. Give it an unused IP on the `servers` network and its `lazymc.*` labels (`<<: *lazymc`, plus group,
   address and port). On the `lazymc` service, publish the port.
4. `scripts/check-compose.sh` catches duplicate ports, data dirs and IPs, addresses that do not match the
   IP, and proxy ports the proxy does not publish; then `scripts/deploy.sh --apply`.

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
scripts/up.sh
```

## CI and tests

`.github/workflows/ci.yml` runs on every PR and push to `main`:

- `yamllint --strict` (config in `.yamllint.yaml`)
- `actionlint` for workflow files
- `shellcheck` for `scripts/*.sh` and the test stubs
- `scripts/check-compose.sh`: `docker compose config` plus duplicate host port / data dir / server IP
  checks and the lazymc port checks
- [bats](https://github.com/bats-core/bats-core) tests in `tests/` for `deploy.sh`, `upgrade.sh`, `up.sh`
  and `migrate-data.sh`. `ssh` and `docker` are stubbed; rsync and the data moves run for real in a temp
  dir. Run locally with `npx bats@1.11.0 tests`.
