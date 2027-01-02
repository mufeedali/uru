# uru-update

OS image updates for a bootc host, on the system bus: check, download and stage, switch channel,
roll back. `bootc` does the work and `skopeo` asks the registry; the service decides what to run
and reports it. D-Bus starts it, and it exits a minute after its last call unless it's working.

## D-Bus: `dev.mufeed.Uru.Update1` at `/dev/mufeed/Uru/Update1`

Properties (all emit changes):

- `State` (s): `idle`, `checking`, `updating` or `rolling-back`.
- `Progress` (d, 0 to 1) and `Phase` (s: `downloading`, `importing`, `staging`) during an update.
  `CanCancel` (b): whether `Cancel` can stop it, true until it stages.
- `Image` (s): the repository followed. `Channel` (s): the tag the next update follows.
  `Channels` (a(ss)): tag and name of each offered channel.
- `BootedVersion`, `StagedVersion` (the next boot's, after an update), `RollbackVersion` (s),
  `RollbackQueued` (b).
- `UpdateAvailable` (b) and `AvailableVersion` (s), as of `LastChecked` (t, seconds since the epoch).
- `LastError` (s): why the last operation failed.

Methods:

- `Check() -> (b available, s version)`: compares the channel's published digest with the
  deployment the next boot runs (`bootc upgrade --check` caches its answer, so it isn't used).
  No authorization: it only asks the registry.
- `Update()`: downloads and stages the channel's image (`bootc upgrade`, or `bootc switch` when the
  channel changed), returning at once; `Progress` follows it from `--progress-fd` (downloading to
  0.6, importing to 0.8, staging to 1) and `Finished` ends it. A restart applies it.
- `Cancel()`: stop the running update while `CanCancel`: bootc and the image proxy it started
  (one process group) get SIGTERM. Nothing the next boot runs has changed before staging, and the
  next `Update()` downloads again. `Finished` reports it as not ok with the message `cancelled`,
  and `LastError` stays empty.
- `SetChannel(s tag)`: follow another channel from the next update on.
- `Rollback()`: boot the previous version next time (`bootc rollback`).
- Signal `Finished(s operation, b ok, s message)`.

`Update`, `Cancel`, `SetChannel` and `Rollback` need the polkit action `dev.mufeed.Uru.update` (granted to the
active local session).

## Channels

`/usr/share/uru-update/channels.toml`, replaced by `/etc/uru-update/channels.toml`:

```toml
[[channel]]
tag = "testing"
name = "Testing"
```

The chosen channel is kept in `/var/lib/uru-update/channel`; without one, the followed tag is the
channel.
