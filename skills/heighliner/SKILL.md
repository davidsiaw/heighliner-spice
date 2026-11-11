---
name: heighliner
description: Boot, run and test a Heighliner (formerly kaiser) app from this sandbox - ANY project containing a Kaiserfile, Steerfile, Heighliner.config or heighliner.config. Read this before doing anything that needs the app's runtime - starting it, running rspec / rubocop / migrations / any test suite, hitting an endpoint, resetting the database, reading logs. Start it ONCE with `heighliner -av up` in the background and run everything else through `heighliner login`; if that first `up` fails, ask the user to run `heighliner up -av` on the host (it may need their credentials); never install the project's Ruby, gems, database or Redis in the sandbox. There is no docker socket on purpose; heighliner is proxied to a spice server that has one.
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

The symptom does not look like heighliner at all: `Connection refused` to
`<env>-redis` (or another service), e.g. on `/sidekiq`. With the service
container gone, its name falls through to the `*.<suffix>` wildcard DNS and
resolves to the proxy, so you get *refused* rather than *does not resolve*.

So: never run `up`, `up -a` or `attach` while a session is alive -- not to
"restart", not "just in case", not in the foreground to see output. Source edits
need no restart in attached mode. Only a changed `Dockerfile`, `Steerfile` /
`Kaiserfile` or `Gemfile`, or a dead app, needs one.

### Restarting

Stop the session you started, wait until it is gone, then start ONE new one:

```sh
p=$(cat /tmp/heighliner-up.pid)
kill "$p"
# Wait until it has really exited. Not `kill -0`: PID 1 here does not reap
# orphans, so the dead process lingers as a zombie and `kill -0` says "alive".
for i in $(seq 60); do ps -o stat= -p "$p" 2>/dev/null | grep -qv '^Z' || break; sleep 1; done
setsid heighliner -av up > /tmp/heighliner-up.log 2>&1 < /dev/null &
echo $! > /tmp/heighliner-up.pid
```

Starting the new one *before* the old one has exited is the bug above.

### Services were stopped anyway

`Connection refused` to `<env>-redis` and friends: make sure only one session
exists, then restart it as above. `up` starts any service container that is not
running. **Do not reach for `heighliner down`** -- it is not needed to bring
services back, and it deletes the database volume (see "When something is
wrong"). If the session that stopped them is not yours (the user's terminal,
another sandbox), say so; that session has to be stopped too.

## Reaching the app

The app is served at `<envname>.<suffix>`, and **the suffix is configurable -
do not assume `lvh.me`**. The attached `up` prints its `docker run` line, which
carries the full hostname, so read it off the log:

```sh
host=$(grep -o 'VIRTUAL_HOST=[^ ]*' /tmp/heighliner-up.log | head -1 | cut -d= -f2)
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

```sh
heighliner login bundle exec rspec
heighliner login bundle exec rubocop
heighliner login bin/rails db:migrate
heighliner root apk add --no-cache curl     # as root -- only when it truly needs root
```

Use `login`. Use `root` only for what genuinely needs root inside the
container (a system package), and say why.

**Anything with shell syntax goes in ONE quoted string.** heighliner joins the
args with spaces and hands them to a shell on the spice server, so an unquoted
`&&`, `|`, `;`, `>` or `$VAR` runs *outside* the container:

```sh
heighliner login "bash -lc 'bundle exec rspec && bundle exec rubocop'"   # right
heighliner login bash -lc 'bundle exec rspec && bundle exec rubocop'     # WRONG: && runs on the server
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

If `heighliner` itself fails with `Tool not installed for shim: ruby`, the
stand-in client (a small Ruby script) is hitting the project's pinned Ruby
through mise. `mise install ruby` (usually a prebuilt download, seconds) fixes the *client*; it is
not a licence to run the project here.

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

Snapshots are per git branch. See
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
