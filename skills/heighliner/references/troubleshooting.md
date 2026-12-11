# Troubleshooting

Read the message `heighliner` printed. Each of these is a distinct cause with a
distinct fix; they are not interchangeable.

## "SPICE_URL is not set"

This sandbox was started without a spice server running, so nothing was wired
up. Nothing you can do from in here. Tell the user to run `sp up` on the host
and restart the sandbox.

## "cannot reach the spice server"

The server was running when this sandbox started but is not answering now,
or DNS cannot resolve it. Host-side: `sp status`, then `sp up`. Again, not
fixable from in here.

## "cwd ... does not exist on the spice server"

The spice server cannot see this directory at the same absolute path. It mounts
the user's home directory; a project outside it is invisible to the server.
Report the path and stop - this is a host-side mount problem.

## "bad or missing token"

The sandbox's `SPICE_TOKEN` does not match the server's, which normally means
the server was restarted with a fresh token after this sandbox started. Restart
the sandbox.

## Permission denied, or a missing file, under a path you cannot see

For example `Permission denied @ rb_sysopen - /home/someone/.heighliner/dnsconf`,
often as a raw Ruby backtrace.

That path is on the **spice server**, not here. This sandbox only has the
project directory mounted, so a home directory shown in such an error does not
exist here at all - `ls` on it correctly says "No such file or directory", and
that is not a second bug.

You cannot fix this. Do not try to create the directory, do not chown anything,
do not look for the docker socket. Report the exact error and tell the user to
run, on the host:

```sh
sudo chown -R "$(id -u):$(id -g)" ~/.heighliner ~/.docker
```

If the path in the error is `~/.kaiser`, name that instead: heighliner used to be
called kaiser and keeps using the old directory when it is the only one there.

The general rule: **an absolute path in an error that does not exist here is the
server's filesystem.** Treat it as a host-side problem and stop.

## "`heighliner <command>` is one for the user rather than spice"

Deliberate, not a bug, and the message says what to ask for. It covers `init`,
`deinit`, `shutdown` and `set`.

Pass the request on in one line and keep going with whatever else you can do.
Being confident the change is correct does not make it yours to make.

## "No Steerfile in current directory"

Every command fails this way, including `show`. The message lists the names
heighliner accepts: `Kaiserfile`, `Steerfile`, `Heighliner.config`,
`heighliner.config`. Read the list it printed rather than assuming.

A `Kaiserfile` is **not** the cause -- it is accepted (it is the pre-rename name
for the same file). If you see this error, you are in the wrong directory: the
project root is wherever that file is. `ls` and check before concluding anything
about the project's setup, and do not create a `Steerfile` to "fix" it.

## "No environment? Please use heighliner init <name>"

The project has not been set up on this server yet, and `init` is the user's to
run. Ask for `heighliner init <name>` on the host - suggest a name based on the
project directory - and continue once it exists.

## The app is served on an unexpected domain

Check rather than assume: `heighliner show http-suffix`. The suffix defaults to
`lvh.me` but is frequently changed. If it genuinely looks wrong, report the
value you saw and what you expected; changing it is the user's to do.

## HTTPS fails, or certificates are missing

`heighliner show cert-source` says where certificates come from. Fixing it means
`heighliner set`, which is the user's. Report what you found.

Try `http://` before concluding anything is broken; most setups do not have
certificates configured at all.

## The database is empty, or fixtures have vanished

Most likely something ran `heighliner down`, which deletes the database volume by
design; the next `up` does not re-provision it. `heighliner db_reset` restores
the `default` snapshot; a named snapshot restores with `heighliner db_load <name>`.

Avoid it next time: restarting never needs a `down` (see "Restarting" in the
main skill), and `heighliner db_save <name>` before a risky step makes it
reversible.

## `Name does not resolve`, `could not translate host name` or `Connection refused` for `<env>-redis` / `<env>-db` (or another service), e.g. on `/sidekiq`

All of these mean the service container is gone. Which message you get depends
on the project's DNS:

- `getaddrinfo: Name does not resolve (redis://<env>-redis:6379)`: the name
  no longer exists.
- `could not translate host name "<env>-db"`: the same, from Postgres.
- `Connection refused`: the name fell through to the wildcard DNS, which points
  at the proxy.

The log of the session that lost the service shows `Stopping service: ...` then
`Cleaning up...`. Search it with `grep -a`, because the log contains NUL bytes.

Almost always this is two `up` sessions for one project. Each `up` / `up -a` /
`attach` kills the running app container; the attached session that owned it then
sees its app exit and stops the services, including the ones the newer session is
using. Check for a second session -- yours (`pgrep -af 'heighliner.*up'`), the
user's terminal, another sandbox -- and get it down to one. `pgrep` cannot see
sessions outside this sandbox; `heighliner login true` succeeding is the only
reliable sign that some app container is up. Then restart that one
session as described in the main skill ("Restarting", including its log check):
`up` starts any service that is not running. `heighliner down` is not needed and
would delete the database.

On newer heighliner, a session that has been replaced prints `Another session
has taken over this environment; leaving its services alone.` instead of
stopping anything. If you see that line, this section is not your problem.

This is not the project's configuration and is not fixed by editing it.

## "App container died. Run `heighliner logs` to see why."

This one *is* yours to fix. The image built and started but the process exited.
In attached mode the reason is at the end of `/tmp/heighliner-up.log`;
otherwise `timeout 20 heighliner logs` (it follows forever without the
`timeout`). Usually a missing dependency, a bad start command, or the app not
binding to `0.0.0.0`.

An app that only listens on `127.0.0.1` inside its container is unreachable from
outside it. It must bind `0.0.0.0` on the port the `Steerfile` exposes.

## "Failed with HTTP status: 500" (or any non-200)

The container is up and answering, but the app is erroring on `/`. The log has
the stack trace. This is an application bug, not a Heighliner problem.

## The build fails

The output is ordinary `docker build` output; read it as such. Note the build
context is the project directory and the `Dockerfile` is the one named in the
`Steerfile`, which is not necessarily `./Dockerfile`.

If it is the FIRST `up` for this project and the failure is about access --
`Permission denied (publickey)`, `401`/`403` from a registry or gem source,
`authentication required`, a 1Password (`op`) error, a missing secret -- it
needs the user's credentials, which neither this sandbox nor spice has. Ask them
to run `heighliner up -av` once on the host (see "If the first `up` fails" in
the main skill), then use their session rather than starting your own.

## "Cannot determine the git branch", or `pull access denied for heighliner` with a tag ending in `-`

- `Cannot determine the git branch of /path: fatal: detected dubious ownership ...`
  (0.11 and later)
- `pull access denied for heighliner ... heighliner:<env>-` or a branch-less tag
  like `heighliner:<env>--` (older releases)

Both mean git on the spice server cannot read this repository, usually because
the files are owned by a different user than the one heighliner runs as. It is
**not** a missing `heighliner init`, and not something to fix by editing the
user's git config from here. Ask the user to fix it on the host (for example
`git config --global --add safe.directory <path>` for the user that runs spice.
A current `sp` runs spice as the user who starts it, so an older spice may be
fixed by `sp update` and `sp up`).

On an older release this case also **deletes the database**: with no branch name
there is no saved default, so `up` re-provisions. Check whether the
`before-first-up` snapshot from the main skill exists and tell the user.

## A command hangs

Almost certainly it is waiting for input that will never come. Nothing here is
attached to a terminal. Re-run it non-interactively - add `-y`, pass the
argument up front, or set the env var it is prompting for.

## `heighliner login` mangles the command

Any of these means heighliner, or a shell outside the container, read part of
the command before the container did:

- `Error: unknown argument '-f'` (or `-c`, `--test`, `--no-owner`...)
- `sh: 1: Syntax error: "(" unexpected`
- `exec: "RAILS_ENV=development": executable file not found`
- the part after `&&` or `;` ran, but not in the container
- `login` with an innocent-looking command started an `up` or a `down`

Do not work around it with escaping. Re-run it in the heredoc form from the
main skill ("Running commands inside the app container"):

```sh
script=$(cat <<'EOF'
<the command, unchanged>
EOF
)
heighliner login "bash -lc '$script'"
```

If `login` ran a `down` by accident, the database volume is gone. Say so straight
away; `heighliner db_reset` restores the branch's saved default.

## `docker` is not installed

Expected. See the main skill. Do not install it, and do not look for the socket.
