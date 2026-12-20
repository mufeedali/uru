# Known Issues

Deferred issues outside Uru's current patch scope.

- **`wcd939x` headphone status controls:** `HPHL Impedance`, `HPHR Impedance`, and `HPH Type` use `SOC_SINGLE_EXT(..., NULL)` without `SNDRV_CTL_ELEM_ACCESS_READ`; ALSA reports them read-write although writes return `EPERM`. `alsactl` restores them from saved mixer state and logs write failures. Fix in the Uru kernel stage by marking the controls read-only.
- **First-boot ALSA state warning:** `alsa-state.service` (`rdaemon`) logs `Cannot open /var/lib/alsa/asound.state` before initializing with UCM. Harmless; fix with the kernel/ALSA state handling, not by disabling state persistence.
