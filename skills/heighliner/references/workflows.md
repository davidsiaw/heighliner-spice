# Workflows

## Environments

`heighliner init <name>` binds the current directory to an environment name and
allocates it host ports. The name becomes the hostname: environment `myapp` is
served at `http://myapp.<suffix>`, where the suffix comes from
`heighliner show http-suffix`. It defaults to `lvh.me` but is frequently changed
- always ask rather than assuming.

One directory, one environment. `heighliner init` in an already-initialised
directory fails and tells you the existing name; that is how you look it up.
`heighliner deinit` releases it.

## Branches

Built images are tagged `heighliner:<env>-<git branch>`, and saved database
snapshots live under `<env>/<branch>/`. The first `up` after switching branches
is therefore a full rebuild.

The database itself is **one volume per environment, shared by all branches**.
Only the snapshots are per branch. That matters on the first `up` on a branch
that has no `default` snapshot yet (a new branch, or one never started here):

- **heighliner released before 0.11:** that `up` **deletes the database volume**
  and provisions a fresh one from the Steerfile's `db_reset_command`. Whatever
  was in the database is gone.
- **0.11 and later:** that `up` keeps the existing data and saves it as the
  branch's `default`. `heighliner db_reset_hard` gives a fresh database on
  purpose.

The main skill's "Start the system" has the one-line snapshot that makes either
case safe.

## Database state

```sh
heighliner db_save <name>       # snapshot
heighliner db_load <name>       # restore
heighliner db_reset             # back to the "default" snapshot
heighliner db_reset_hard        # delete the volume and re-provision
```

`default` is created automatically the first time `heighliner up` provisions the
database, by running the Steerfile's `db_reset_command`. `db_reset` is the fast
way back to a clean fixture set between test runs; `db_reset_hard` is the slow
way when the database itself is corrupt.

**Take a named snapshot before anything that could lose data**, in particular
before `heighliner down`, which is destructive by design. Named snapshots
restore reliably, so `db_save` costs one command and makes the step reversible:

```sh
heighliner db_save before-i-try-this
```

Restarting the application does not require `down` at all - stop your one
`heighliner -av up` session and start it once more, and the database survives.
If you do use `down`,
`down` then `up` then `db_reset` is one unit of work; leaving it half-done
leaves the environment in a state the user did not ask for.

A path starting with `./` writes into the current directory instead of the
config directory, e.g. `heighliner db_save ./fixture.tar.bz`.

## Services

A `Steerfile` may declare extra containers:

```ruby
service :redis, image: "redis:7"
```

They are started by `up` (only if not already running) and **stopped when an
attached session's app exits** - which is also what happens to a running
session when a second `up` kills its app container. Keep one session per
project; see "ONE session at a time" in the main skill. They are reachable
from the app container by the name `<env>-<service>`, not by `localhost`.

## Reaching things

Everything shares one docker network, and this sandbox is on it:

- The app through the proxy: `http://<env>.<suffix>`
  (`suffix=$(heighliner show http-suffix)`)
- The app container directly: `http://<env>-app:<exposed port>` - this bypasses
  the proxy and DNS entirely, so it is the better check when you are trying to
  work out *whether* the proxy is the problem
- The database: `<env>-db` on the port the `Steerfile` declares
- A service: `<env>-<service>`

Host port mappings are irrelevant here - those exist for the user's browser, not
for this sandbox.

## The Steerfile

It is Ruby, evaluated at load. The parts you will meet:

| Directive | Meaning |
|---|---|
| `dockerfile "path"` | which Dockerfile to build |
| `expose "3000"` | the port the app listens on inside the container |
| `db image, port:, data_dir:, ...` | the database container |
| `app_params "-e FOO=bar"` | extra docker flags for the app container |
| `db_reset_command "..."` | how to build the default database state |
| `attach_mount "from", "to"` | bind mounts added by `attach` |
| `type :http` | makes `up` wait for a 200 before returning |

## Inspecting configuration

```sh
heighliner show http-suffix    # domain suffix, e.g. lvh.me or something custom
heighliner show ports          # host ports for app and db (not usable from here)
heighliner show cert-source    # where HTTPS certificates come from
```

Bare `heighliner show` lists these and exits non-zero; that is not a failure.

Strings are ERB-evaluated, so `<%= db_container_name %>` works inside
`app_params` - that is how the app is given its `DATABASE_URL`.

Treat this file as shared project configuration. Changing it changes it for
everyone, so say what you changed and why.
