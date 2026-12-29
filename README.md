# minecraft-java-hosting

All Minecraft Java servers on one Docker host, managed as one Docker Compose
project ([`compose.yaml`](compose.yaml)) using the
[`itzg/minecraft-server`](https://github.com/itzg/docker-minecraft-server) image.

## Servers

All of them run on demand: the host ports belong to the `lazymc` proxy, which starts a server when a player
joins and stops it again once nobody has played on it for a while (see [On-demand servers](#on-demand-servers)).
Join at `<host>:<port>`.

A client must run exactly the Minecraft version of the server it joins, so the servers are grouped by that
version below: one launcher instance per group (e.g. in [Prism Launcher](https://prismlauncher.org/)) joins
every server in it. Maps are described under [Map servers](#map-servers). PvP is on everywhere (the vanilla
default).

### Newest release (now 26.4.1), vanilla

Prism: version 26.4.1, no mod loader. `sprint-racer` is pinned to 26.4.1, the version its map needs; the others
follow the newest release on each upgrade (see [Upgrading servers](#upgrading-servers)), so after a new release
they need a new instance and this group splits.

| Service                 | Port  | World                          | Mode      | Difficulty | Notes                                                       |
| ----------------------- | ----- | ------------------------------ | --------- | ---------- | ----------------------------------------------------------- |
| `minecraft-przetrwanie` | 25565 | generated                      | survival  | easy       |                                                             |
| `minecraft-kreatywny`   | 25566 | generated                      | creative  | easy       | monsters off ([game rule](#game-rules))                     |
| `redstone`              | 25570 | generated                      | creative  | easy       | monsters off ([game rule](#game-rules))                     |
| `pvp`                   | 25581 | generated                      | survival  | normal     | for PvP fights                                              |
| `parkour`               | 25579 | generated, superflat           | creative  | easy       | command blocks; everyone is op; no mobs; always sunny       |
| `harry-potter`          | 25571 | map: The World of Harry Potter | adventure | peaceful   |                                                             |
| `mapa-swiata`           | 25572 | map: Earth Map World           | creative  | peaceful   | world border 5120 blocks wide                               |
| `sprint-racer`          | 25576 | map: Sprint Racer              | adventure | normal     | requires its resource pack: accept it on first join (49 MB) |

### 26.3, vanilla

Prism: version 26.3, no mod loader.

| Service            | Port  | World                   | Mode      | Difficulty | Notes |
| ------------------ | ----- | ----------------------- | --------- | ---------- | ----- |
| `parkour-spiral`   | 25573 | map: Parkour Spiral 3   | adventure | peaceful   |       |
| `parkour-paradise` | 25574 | map: Parkour Paradise 3 | adventure | peaceful   |       |

### 26.1.2, vanilla

Prism: version 26.1.2, no mod loader.

| Service    | Port  | World         | Mode     | Difficulty | Notes                                        |
| ---------- | ----- | ------------- | -------- | ---------- | -------------------------------------------- |
| `oneblock` | 25578 | map: OneBlock | survival | easy       | all players share one block; texts in Polish |

### 1.21.11, vanilla

Prism: version 1.21.11, no mod loader.

| Service      | Port  | World           | Mode      | Difficulty | Notes                          |
| ------------ | ----- | --------------- | --------- | ---------- | ------------------------------ |
| `voxel-park` | 25577 | map: Voxel Park | adventure | easy       | a few minigames fight monsters |

### 1.21.4, vanilla

Prism: version 1.21.4, no mod loader.

| Service             | Port  | World                      | Mode      | Difficulty | Notes |
| ------------------- | ----- | -------------------------- | --------- | ---------- | ----- |
| `mysterious-island` | 25569 | map: The Mysterious Island | adventure | easy       |       |

### 1.21.1, Fabric + Cobblemon

Prism: version 1.21.1, mod loader Fabric; then add the mods Cobblemon 1.8.4 and Fabric API (Edit, Mods,
Download mods). Cobblemon must be the same version as on the servers, which pin it in `compose.yaml`.

| Service                 | Port  | World     | Mode     | Difficulty | Notes |
| ----------------------- | ----- | --------- | -------- | ---------- | ----- |
| `cobblemon-przetrwanie` | 25567 | generated | survival | easy       |       |
| `cobblemon-kreatywny`   | 25568 | generated | creative | easy       |       |

## Layout on the host

```
~/minecraft-java-hosting/      # compose.yaml, icons/, scripts/, systemd/ (synced by scripts/deploy.sh)
~/minecraft-java-hosting/.env  # host-only settings: PACKS_URL (required), DATA_ROOT (optional)
~/minecraft-data/<service>/    # each server's /data volume (worlds, configs, mods)
```

`.env` next to `compose.yaml` on the host is not in git and deploys leave it alone. It must set
`PACKS_URL` (see [Resource packs](#resource-packs)); `DATA_ROOT` overrides the data root.

## Deploying changes (from your machine)

Local settings live in `.env`, which is gitignored and loaded by [direnv](https://direnv.net/)
through `.envrc`. Set it up once:

```sh
cp .env.example .env   # set DEPLOY_HOST=user@host
direnv allow
```

```sh
scripts/deploy.sh --dry-run    # validate, show compose.yaml diff, change nothing
scripts/deploy.sh              # sync compose.yaml, icons/, scripts/, systemd/; servers untouched
scripts/deploy.sh --apply      # sync, then scripts/up.sh (kicks everyone if a server or the proxy changed, else nobody)
scripts/deploy.sh --upgrade    # sync, then upgrade all servers (below)
```

The target is `DEPLOY_HOST` (required) and `DEPLOY_DIR` (default `minecraft-java-hosting` in the
remote user's home). The host has no GitHub access, so this is how files get there.

## Upgrading servers

`scripts/upgrade.sh` (on the host) or `scripts/deploy.sh --upgrade` (from your machine):

1. refuses if any player is online (override with `--force`)
2. `docker compose stop`
3. `docker compose pull`; if this fails the servers still come back on their old images
4. `scripts/up.sh --all`, which starts the proxy, then boots every server once behind it to check that it
   works (see [Starting the stack](#starting-the-stack))
5. `docker image prune -f`: deletes the old images the pull left untagged (about 0.9 GB per server image
   per upgrade otherwise); a failure here only warns

Vanilla servers without a pinned `VERSION` also pick up the newest Minecraft release on start. Servers
with a pinned `VERSION` keep it: the Cobblemon servers stay on `1.21.1`, and map servers on the version
their map needs (see [Servers](#servers)).

Cobblemon itself is pinned to `1.8.4` (`MODRINTH_PROJECTS: "cobblemon:1.8.4F"`), because players' clients must
run the same version. To move to a newer release, change the pin on both Cobblemon servers (version numbers
are on [Modrinth](https://modrinth.com/mod/cobblemon/versions); `F` is the Fabric build), deploy, and update the
players' clients at the same time. Fabric API is a dependency and still follows the newest release for 1.21.1.

## Starting the stack

Start the stack and apply changes with [`scripts/up.sh`](scripts/up.sh) (`scripts/deploy.sh --apply` runs it
on the host). It only touches what changed:

1. recreate the containers of servers whose settings or image changed. If none did, steps 2 and 4 are
   skipped and nobody is kicked (unless the proxy's own settings changed)
2. stop the `lazymc` proxy, which stops every server behind it (this kicks everyone); it reads the servers'
   settings only when it starts
3. start the proxy, its Docker API filter (`docker-api`) and the resource pack server (`packs`). A few
   seconds after step 2, every server that did not change can be joined again
4. behind the proxy, boot the changed servers one at a time: start, wait until healthy, stop. This checks
   that each still boots and runs first-start downloads (maps, mods). Until its turn comes a changed server
   cannot start, but joining it moves it to the front of the queue: the player is held or asked to retry, as
   for any sleeping server. A server that is in use when its check ends stays up, and the proxy puts it to
   sleep once it is empty

`scripts/up.sh --all` boots every server in step 4, changed or not. Use it to check them all, or to check
servers again that failed or whose check was interrupted: a server counts as changed only until it has been
started once. After an interrupted run, re-run `scripts/up.sh`: changed servers that did not get their turn
cannot be woken until then.

Changes to the shared anchors (`x-env`, `x-server`, `x-lazymc`) change every server. Changing the content of a
mounted file (`icons/`) changes none; servers pick it up the next time they start.

It exits 2 if the proxy is up but some servers failed (didn't become healthy, couldn't be stopped, or
never started; the error says which), and 1 if the proxy or one of its support services (`docker-api`, `packs`) did not come up.

A plain `docker compose up -d` does the same in one go when nothing is running: the proxy is last in the
start chain, and when it starts it stops every server. But when the proxy is already running, compose
starts the sleeping servers behind its back, and lazymc (0.2.11) then either never puts them to sleep or
stops them right away. So after any `docker compose up` or `start` of servers, run
`docker compose restart lazymc`. (`scripts/up.sh` stops the servers it boots itself, unless players are on
them: lazymc does put those to sleep.)

Starting many JVMs at once overloads the host, so a plain `docker compose up -d` also starts them one at
a time:

- **Start chain**: each server `depends_on` the previous one with `condition: service_healthy`, so it
  starts only after the previous one is up. `required: false` means a server that crashes or never
  becomes healthy only delays the chain (by up to ~6 min). Health is probed every 5s during startup, so a
  healthy server unblocks the next one quickly.
- **Host boot**: the [`systemd/minecraft@.service`](systemd/minecraft@.service) template unit stops the
  stack on shutdown (so Docker does not auto-start the proxy) and runs `scripts/up.sh` at boot, which
  starts the proxy with the servers asleep. The instance name is the user that owns
  `~/minecraft-java-hosting`. Install once on the host, as that user:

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
  "Serwer śpi. Dołącz, żeby go obudzić." Until a server has been woken once since the proxy started, it
  also shows "Śpi na 100%" in red where the version goes (`lazymc.public.version`); after that, the real
  version. Joining works either way. That label must contain a number (see the comment in `compose.yaml`),
  or the proxy falls back to an old lazymc build that breaks current clients.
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
scripts/up.sh                             # apply changes (see Starting the stack)
scripts/up.sh --all                       # restart and check every server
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

## Operators

`OPS` in the `x-env` anchor in `compose.yaml` lists the operators of every server (comma-separated player
names). The image merges them into each server's `ops.json` on every start, so operators added in game with
`op <player>` stay. For the same reason, removing a name from `OPS` does not take the rights away: also run
`deop <player>` in the console of each server.

On `parkour`, `parkour-spiral` and `parkour-paradise` every player is an operator: `RCON_CMDS_ON_CONNECT` runs
`op @a` within about 10 s of a player joining. The image only notices that the player count went up, so someone
who joins in the same 10 s as another player leaves gets the rights at the next join. Operators have full rights
(level 4), including `/stop`, `/ban` and `/deop`. To undo it, remove the command and `deop` the players.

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

These servers run a downloaded map instead of a generated world. Those in adventure mode let players use
buttons, doors and levers but not break or place blocks.

| Service             | Map                                                                                                           | Saved in |
| ------------------- | ------------------------------------------------------------------------------------------------------------- | -------- |
| `mysterious-island` | [The Mysterious Island](https://www.curseforge.com/minecraft/worlds/the-mysterious-island) by Daniel_Boone_MC | 1.21.4   |
| `harry-potter`      | [The World of Harry Potter](https://www.curseforge.com/minecraft/worlds/the-world-of-harry-potter)            | 1.8      |
| `mapa-swiata`       | [Earth Map World](https://www.curseforge.com/minecraft/worlds/earth-map-world)                                | 1.19.2   |
| `parkour-spiral`    | [Parkour Spiral 3](https://hielkemaps.com/maps/parkour-spiral-3) by Hielke                                    | 26.3     |
| `parkour-paradise`  | [Parkour Paradise 3](https://hielkemaps.com/maps/parkour-paradise-3) by Hielke                                | 26.3     |
| `sprint-racer`      | [Sprint Racer](https://www.curseforge.com/minecraft/worlds/sprint-racer) by Flamingosaurus and AriaZeroQueen  | 26.4     |
| `voxel-park`        | [Voxel Park](https://www.curseforge.com/minecraft/worlds/voxel-park) by VoxelForgeStudios                     | 1.21.11  |
| `oneblock`          | [OneBlock](https://ijaminecraft.com/oneblock) by IJAMinecraft                                                 | 26.1     |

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

- **`parkour-spiral`, `parkour-paradise`**: Hielke's parkour maps (levels with timers, ranks and a
  leaderboard; multiplayer friendly, almost no text), straight from hielkemaps.com. Their datapacks target
  26.3, so `VERSION` is pinned to it; on peaceful. The worlds still list the author's editor mod (Axiom)
  among their datapacks and game rules, so the log shows "Missing data pack axiom" and a game-rule parse
  error on start; the map's vanilla game rules load fine.
- **`sprint-racer`**: kart racing with items, 50 tracks and battle arenas, for any number of players. The
  map must run on 26.4.x (`VERSION: "26.4.1"`). The server settings come from the map's readme (normal
  difficulty, view and simulation distance 10, flight allowed). Its resource pack is required and served
  by `packs` (see [Resource packs](#resource-packs)); players accept it when they join (49 MB once).
- **`voxel-park`**: an amusement park with 20+ minigames and parkour courses; a few games fight monsters,
  so it is on easy, the map's own difficulty. Pinned to `1.21.11`, the map's version. Two fixes for the
  map:
  - Its world icon is too big for the server list: the status reply would exceed the protocol's string
    limit, so pings (and the health check) fail. The server uses [`icons/voxel-park.png`](icons/) instead
    (`ICON`); the server prefers `server-icon.png` over the world's icon.
  - Its join function `fun:init` uses game rule names that 1.21.11 renamed, so it does not load (an error
    in the log on start). The world already has its game rules saved, and `MODE` makes players adventure;
    `RCON_CMDS_ON_CONNECT` grants the roots of its four advancement tabs, which hold the park's checklists.
- **`oneblock`**: IJAMinecraft's original OneBlock. All players share one block that refills with new
  blocks, mobs and chests, phase by phase (survival, easy). The datapack only supports 26.1.x, so it runs
  `26.1.2`. Spawn protection is off, or only operators could mine the block. The map's texts are switched
  to Polish on every start (`function ija-one-block:generated/language/set` in `RCON_CMDS_STARTUP`).
  `WORLD` points at the author's download, whose URL has no version in it.

Every new map server force-loads its world spawn chunk on start, for the reason described under
`harry-potter`.

## Resource packs

Some maps (here `sprint-racer`) ship a resource pack inside their world folder. Single player loads it from
there, but a dedicated server does not send it to players. Instead, the `packs` service (nginx) serves
those files over HTTP, and the map server's `RESOURCE_PACK` points players at it. Players' clients download
it directly from the host, so `packs` publishes port 8080 and is always on.

- **Setup, once per host**: set the address players use to reach the host in
  `~/minecraft-java-hosting/.env`, e.g. `PACKS_URL=http://192.0.2.10:8080` (no trailing slash). It is not
  in git, because the repo is public. `compose.yaml` refuses to render without it, so a deploy to a host
  that lacks it stops at validation.
- **What is served**: only the exact paths in the `packs-site` config in `compose.yaml`, mapped to files in
  the map servers' data, which `packs` mounts read-only; everything else is a 404.
- **Adding a pack**: add a `location = /<name>.zip` to `packs-site`, mount the server's data dir on
  `packs`, and set the server's `RESOURCE_PACK` (`${PACKS_URL}/<name>.zip`), `RESOURCE_PACK_SHA1` (the
  file's SHA-1, so clients can cache it) and `RESOURCE_PACK_ENFORCE` if the map needs it.

## Adding a server

1. Add a service to `compose.yaml` (copy an existing one; `<<: *server` pulls in shared settings).
2. Mount `${DATA_ROOT:-~/minecraft-data}/<service>:/data` and add it to the end of the start chain
   (`depends_on: {<last-service>: *after}`).
3. Give it an unused IP on the `servers` network and its `lazymc.*` labels (`<<: *lazymc`, plus group,
   address and port). On the `lazymc` service, publish the port, and move the proxy's `depends_on` to the
   new last server.
4. If it needs a resource pack, serve it through `packs` (see [Resource packs](#resource-packs)).
5. `scripts/check-compose.sh` catches duplicate ports, data dirs and IPs, addresses that do not match the
   IP, and proxy ports the proxy does not publish; then `scripts/deploy.sh --apply`.

## CI and tests

`.github/workflows/ci.yml` runs on every PR and push to `main`:

- `yamllint --strict` (config in `.yamllint.yaml`)
- `actionlint` for workflow files
- `shellcheck` for `scripts/*.sh` and the test stubs
- `scripts/check-compose.sh`: `docker compose config` plus duplicate host port / data dir / server IP
  checks and the lazymc port checks
- [bats](https://github.com/bats-core/bats-core) tests in `tests/` for `deploy.sh`, `upgrade.sh` and
  `up.sh`. `ssh` and `docker` are stubbed; rsync runs for real in a temp dir. Run locally with
  `npx bats@1.11.0 tests`.
