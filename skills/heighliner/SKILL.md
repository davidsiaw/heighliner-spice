---
name: heighliner
description: Boot, run and test a Heighliner (formerly kaiser) app from this sandbox - ANY project containing a Kaiserfile, Steerfile, Heighliner.config or heighliner.config. Read this before doing anything that needs the app's runtime - starting it, running rspec / rubocop / migrations / any test suite, hitting an endpoint, resetting the database, reading logs. Start it ONCE with `heighliner -av up` in the background and run everything else through `heighliner login` (anything with a flag or shell syntax as one heredoc-built `bash -lc '...'` argument, see "Running commands inside the app container"); if that first `up` fails, ask the user to run `heighliner up -av` on the host (it may need their credentials); never install the project's Ruby, gems, database or Redis in the sandbox. There is no docker socket on purpose; heighliner is proxied to a spice server that has one.
---

# Heighliner in this sandbox

This project is run by Heighliner: a `Kaiserfile` / `Steerfile` describes one
app container, at most one database container and any service containers
(Redis, ...), and `heighliner` starts them.

**The project's runtime is the app container, not this sandbox.** Do not
`bundle install`, install the project's Ruby or Node, install Postgres / MySQL /
Redis (no `pa-apt`, no `mise`), or start `rails s` / `rspec` here. None of that
is the environment the project is built for, and every "works here" result is
meaningless. Start the system with heighliner and work inside it:

```sh
heighliner -av up      # once, in the background -- see "Start the system"
heighliner login bundle exec rspec
heighliner login bundle exec rubocop
```

**There is no docker socket here, by design.** `/var/run/docker.sock` does not
exist and `docker` is not installed. Do not try to install it and do not treat
its absence as the fault. `heighliner` at `/opt/spice/heighliner` forwards every
command to a spice server that holds the socket, runs the real heighliner there,
and streams the result back. Use it exactly like the real CLI.

## Check it works first

```sh
heighliner show http-suffix
```

That exercises the whole path - network, auth, the project directory being
visible to the server, Steerfile parsing - and prints the domain suffix you will
need below. If it fails, the message says what to do; the common ones are in
[references/troubleshooting.md](references/troubleshooting.md). Do not debug
further until this succeeds.

Note that bare `heighliner show` is *supposed* to fail: it lists what can be
shown and exits non-zero. Always give it an argument.

## If this project still says kaiser

Heighliner used to be called kaiser, and the rename left nothing for you to do:

- `kaiser` is on the PATH here and runs the same binary, so an old script or
  README that calls it still works.
- A `Kaiserfile` is read as-is. The accepted names are `Kaiserfile`, `Steerfile`,
  `Heighliner.config` and `heighliner.config`; the contents are identical.
- Config lives in `~/.kaiser` on an old install, and heighliner keeps using it.

So **do not rename a `Kaiserfile`**, and do not add a `Steerfile` beside one. It
already works, and doing either would change the project for everyone on it. If
both files exist, `Steerfile` is the one that wins.

## Start the system: `heighliner -av up`, once, in the background

`-a` (attach) runs the app with the project source bind-mounted, so your edits
are live without a rebuild. `-v` puts docker's build and app output in the log.
`heighliner -av up` and `heighliner up -av` are the same command.

Attached mode runs **in the foreground until the app exits**, so start it in the
background, in its own session, with its output in a log file:

```sh
# 0. Is something already running? If this succeeds an app container exists.
#    If it is the session you started (below), use it. Otherwise it is someone
#    else's -- the user's terminal, another sandbox, an earlier plain `up` --
#    so use it too, say so, and ask before replacing it. Never start a second
#    session over it (see "ONE session at a time"). "No environment?" here
#    means the project needs `heighliner init` first (the user's to run).
heighliner login true && echo ALREADY_UP

# 0b. Nothing running? Snapshot the database before your first `up` in this
#     sandbox. A released heighliner older than 0.11 DELETES the database on
#     the first `up` on a branch with no saved default (see "Branches" in
#     references/workflows.md). This takes seconds and is harmless otherwise.
#     If that `up` then comes back with an empty database, restore with
#     `heighliner db_load before-first-up` and say so.
heighliner db_save before-first-up

# 1. Start it exactly once. setsid keeps it alive if a later tool call is
#    cancelled or times out; the PID is how you stop it cleanly later.
setsid heighliner -av up > /tmp/heighliner-up.log 2>&1 < /dev/null &
echo $! > /tmp/heighliner-up.pid

# 2. Watch the log until the app is serving (the first run is a full docker
#    build and can take minutes). Short, bounded checks -- never `tail -f`.
tail -n 40 /tmp/heighliner-up.log
```

Attached mode does **not** wait for the app to answer HTTP the way a plain `up`
does, so readiness is yours to check: the app server's "Listening on ..." line
in the log, or the app answering by hostname (below). If the app dies, the
background `heighliner` exits on its own and the log shows why.

(Every command in this skill that runs something inside the container uses the
heredoc form in "Running commands inside the app container". Read that before
your first `heighliner login` with a flag or a quote in it.)

This background job is the one sanctioned exception to "background is a last
resort": the session owns the services, so it has to outlive your tool calls.

### If the first `up` fails: ask the user to run it

A first `up` often needs the user's own credentials: private gems or git
submodules over ssh, a private registry login, a 1Password item for certificates
or secrets. None of those are in this sandbox or on the spice server, and they
are not yours to obtain. So when `heighliner -av up` fails during setup or the
build, do not work around it -- no editing the `Dockerfile`/`Kaiserfile`, no
installing the stack here. Stop and ask, in one line, with the error it printed:

> `heighliner -av up` failed with `<the exact error>`. It probably needs your
> credentials for the first build; please run `heighliner up -av` once in this
> project on your host and tell me when the app is up.

When they say it is up, **their terminal now holds the session.** Do not start
your own `up` over it (that is the two-session bug below); check with
`heighliner login true` and work through `heighliner login`. If you need a
restart later, ask them to restart theirs.

Then check the environment is sound before changing anything, by running the
project's own checks inside the container (see "Running commands inside the app
container") -- typically `rspec` and `rubocop`. That is your baseline: note what
already fails before you edit anything, so you do not chase it as your own bug.

## ONE session at a time -- why a second `up` breaks the first

From heighliner's own code (`attach_app`): `up -a` starts the services, runs the
app in the foreground, and when the app exits it **stops the services**. Every
`up`, `up -a` and `attach` begins by killing the existing app container. So a
second `up` while a session is running:

1. kills the first session's app container;
2. the first session sees its app exit and stops the services -- Redis included
   -- that the second session has just started using.

The symptom does not look like heighliner at all. The app logs a lookup or
connection failure for a service or the database, e.g. on `/sidekiq`:

- `getaddrinfo: Name does not resolve (redis://<env>-redis:6379)`
- `could not translate host name "<env>-db"`
- `Connection refused` to `<env>-redis`

Which one you get depends on the project's DNS. All three mean the same thing:
the service container is gone. The log of the session that lost it shows
`Stopping service: ...` and then `Cleaning up...`.

Newer heighliner records which session owns the environment, so a replaced
session prints `Another session has taken over this environment; leaving its
services alone.` and stops nothing. Do not count on that: follow the rule
below regardless.

So: never run `up`, `up -a` or `attach` while a session is alive -- not to
"restart", not "just in case", not in the foreground to see output. Source edits
need no restart in attached mode. Only a changed `Dockerfile`, `Steerfile` /
`Kaiserfile` or `Gemfile`, or a dead app, needs one.

### Restarting

Stop the session you started, wait until **the app container** is gone, then
start ONE new one:

```sh
p=$(cat /tmp/heighliner-up.pid)
kill "$p"
# Wait for the session to end on the spice server, not just here: the app
# container must be gone. Waiting for the local PID is not enough, because the
# server side can outlive it.
for i in $(seq 30); do heighliner login true >/dev/null 2>&1 || break; sleep 2; done
heighliner login true >/dev/null 2>&1 && echo STILL_UP
```

- **No `STILL_UP`:** start the new session:

  ```sh
  setsid heighliner -av up > /tmp/heighliner-up.log 2>&1 < /dev/null &
  echo $! > /tmp/heighliner-up.pid
  ```

- **`STILL_UP` after killing a session you started** (its PID was in your
  file): on the heighliner released today, a killed session leaves its app
  container running; newer heighliner removes it. The container is your own
  leftover, so start the new session as above: it replaces that container. The
  log check below catches the teardown this can cause.
- **`STILL_UP` and you started no session in this sandbox:** the container
  belongs to the user's terminal, another sandbox, or a session whose sandbox
  died. Do not start an `up` over it. Say what you found and ask. (A current
  spice server ends the session of a vanished sandbox by itself within a minute
  or two, so checking once more shortly is reasonable.)

Once the new session is running, check its log for the teardown, with `-a`
because the log contains NUL bytes and plain `grep` only says "binary file
matches":

```sh
grep -a -E 'Stopping service:|Cleaning up\.\.\.|Another session has taken over' /tmp/heighliner-up.log
```

- **Nothing, or only `Another session has taken over`:** the restart is clean.
  The second line comes from the *old* session, which correctly left your
  services alone.
- **`Stopping service:` and `Cleaning up...` while the app should be running:**
  the new session was torn down. Restart once more with the same steps. If it
  happens again, stop and report it; do not keep looping.

Starting the new session *before* the old app container has gone is the bug
above.

### Services were stopped anyway

Any of the three symptoms above (`Name does not resolve`, `could not translate
host name`, `Connection refused`) for `<env>-redis`, `<env>-db` and friends: make
sure only one session exists, then restart it as above. `up` starts any service container that is not
running. **Do not reach for `heighliner down`** -- it is not needed to bring
services back, and it deletes the database volume (see "When something is
wrong"). If the session that stopped them is not yours (the user's terminal,
another sandbox), say so; that session has to be stopped too.

## Reaching the app

The app is served at `<envname>.<suffix>`, and **the suffix is configurable -
do not assume `lvh.me`**. The attached `up` prints its `docker run` line, which
carries the full hostname, so read it off the log:

```sh
host=$(grep -ao 'VIRTUAL_HOST=[^ ]*' /tmp/heighliner-up.log | head -1 | cut -d= -f2)
curl -sS -o /dev/null -w '%{http_code}\n' "http://$host"
```

(`heighliner show http-suffix` gives the suffix on its own. Do not try
`heighliner init x` to discover the name: `init` is refused here.)

If the user has HTTPS certificates set up for that suffix, `https://` works too;
try `http://` first.

This resolves because the sandbox shares Heighliner's docker network and DNS.
Prefer it over guessing ports - `-p` bindings are on the host, not here.

## Running commands inside the app container

This is where all the project's work happens: tests, linters, migrations,
generators, gem installs. They need the session above to be running.

Use `login`. Use `root` only for what genuinely needs root inside the
container (a system package), and say why.

### The one way to run a command: a heredoc into `bash -lc '...'`

Use this for **every** command that has a flag, a quote, `$`, `( )`, `&&`, `;`,
`|`, `>` or `VAR=x` in it, and that is most of them. Copy it as is and change
only the lines between the `EOF`s:

```sh
script=$(cat <<'EOF'
cd spec && RAILS_ENV=test bundle exec rspec -fd --tag focus; echo "exit=$?"
EOF
)
heighliner login "bash -lc '$script'"
```

- The quoted `<<'EOF'` means this sandbox's shell leaves the script alone: no
  `$`, `$(...)` or quote is expanded here.
- The whole command reaches heighliner as **one** argument, so heighliner
  cannot read its flags (`-fd`, `-c`, `--test`) or its words (see below).
- Inside the container, `bash -lc` runs it with the login environment (PATH,
  rbenv/mise and so on).
- **The one rule:** the script must not contain a single quote `'`. Use double
  quotes instead: `psql -c "select version()"`. If you really need `'`, see
  "Longer scripts" below.
- Put `echo "exit=$?"` last when you need the exit status of something that is
  not the last command.
- `root` works the same way: `heighliner root "bash -lc '$script'"`.
- No bash in the image (`executable file not found` for `bash`, common on
  alpine)? Use `sh -lc` in exactly the same place.

This form behaves identically on every heighliner version. Plain forms do not:

| What you typed | What older heighliner does |
|---|---|
| `heighliner login bundle exec rspec -fd` | `Error: unknown argument '-f'`: heighliner reads `-fd` as its own flag |
| `heighliner login psql -c 'select version()'` | Same: `-c` is taken. Without flags, `( )` gives `sh: Syntax error: "(" unexpected` |
| `heighliner login RAILS_ENV=test rspec` | `exec: "RAILS_ENV=test": executable file not found` |
| `heighliner login 'a && b'` | `b` runs **on the spice server**, not in the container |
| `heighliner login echo down` | **runs `heighliner down`**, which deletes the database. Any word that is a subcommand (`up`, `down`, `init`, `db_reset`...) is picked up from anywhere on the line |
| `heighliner login -- bundle exec rspec -fd` | Works, but `--` does not stop the subcommand word problem above. Do not rely on it |

A command of plain words with no flags, such as `heighliner login bundle exec
rspec` or `heighliner login bin/rails db:migrate`, is safe as it is. The
precheck `heighliner login true` is safe too. For anything else, use the heredoc.

### Longer scripts, or ones that need `'`

Write the script to a file inside the project, run it through the same form, and
delete it afterwards. It must be under a directory the app container mounts
(`tmp/` usually is), and **it must not be left for rubocop or git to find**:

```sh
cat > tmp/agent-run.sh <<'EOF'
set -e
bundle exec rails runner 'puts User.count'
EOF
heighliner login "bash -lc 'bash tmp/agent-run.sh'"; rm -f tmp/agent-run.sh
```

You are not attached to a terminal, so **never run a command that waits for
input** - no bare `bash`/`sh`, no `rails console`, no editors, no prompting
installers. Pass the whole command up front. Give long suites a tool timeout;
a `login` that is killed does not affect the running session.

## When something is wrong

Look at `/tmp/heighliner-up.log` first: in attached mode it *is* the app's
output. `heighliner logs` also works, but it follows forever (`docker logs -f`),
so bound it: `timeout 20 heighliner logs`.

To restart, follow "Restarting" above. Never a second `up`.

If `heighliner` itself fails with `Tool not installed for shim: ruby`, or with
mise saying a `mise.toml` is `not trusted`, the stand-in client (a small Ruby
script) has picked up the *project's* Ruby through mise. Current clients choose
their own Ruby and do not hit this; an older one does. Run it with the
sandbox's own Ruby instead:

```sh
"$(cd / && mise which ruby)" "$(command -v heighliner)" show http-suffix
```

Do **not** `mise trust` the user's repository and do not `mise install` the
project's Ruby to get past this: both change things that are not yours, and
neither is a licence to run the project here.

**`heighliner down` is destructive to development data by design.** It stops
the app and database and deletes the database volume, and the next `up` does
not re-provision it (the saved `default` snapshot already exists), so the
database comes back empty until `heighliner db_reset`.

If you do need `down`, treat `down` then `up` then `db_reset` as a single unit
of work, and do not stop part-way. Before any `down` whose data you care about,
take a named snapshot:

```sh
heighliner db_save before-migration-experiment
```

Named snapshots restore reliably, so that one command is what turns a risky step
into a reversible one. Ask before discarding data you did not create.

## Database

```sh
heighliner db_reset         # restore the saved default state
heighliner db_save <name>   # snapshot current state
heighliner db_load <name>   # restore a snapshot
```

Snapshots are per git branch; the database volume is not. On a heighliner
older than 0.11 the first `up` on a branch without a saved default deletes
the database, which is why "Start the system" snapshots first. See
[references/workflows.md](references/workflows.md) for environments, services
and branch behaviour.

## Four commands belong to the user

`init`, `deinit`, `shutdown` and `set` are refused, and spice will tell you so
with a short explanation and what to ask for. They are either a setup decision
or they affect every project sharing the server, so a person makes the call.

This is a small list on purpose. Everything that matters day to day is yours:
`up`, `down`, `attach`, `logs`, `login`, `root`, every `db_*` command, and all
of `show`.

When you hit one, the useful move is the same each time: **say plainly what you
were trying to do and what you need**, then continue with the rest of the work.
A one-line request the user can act on is worth far more than a workaround.

- Not initialised yet? Ask for `heighliner init <name>` on the host, then carry
  straight on.
- Think the shared containers are wedged? Restart your one session first (see
  "Restarting"); that fixes it most of the time.
- Suffix or certificates look wrong? `heighliner show http-suffix` and
  `heighliner show cert-source` are yours to read - report what they say.

Being right that a setting is wrong does not make it yours to change, and
nobody expects you to work around it.

## Rules

- Report what `heighliner` actually printed. Its errors are specific; do not
  paraphrase them into "it didn't work".
- Do not edit the `Steerfile` to work around a failure without saying so - it is
  shared configuration that every developer on the project gets.
- If the spice server is down, that is a host-side fix the user must make
  (`sp up`). Say so and stop rather than looking for another way to run docker.
