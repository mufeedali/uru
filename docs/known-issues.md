# Known Issues

Deferred issues outside Uru's current patch scope.

- **First-boot ALSA state warning:** `alsa-state.service` (`rdaemon`) logs `Cannot open /var/lib/alsa/asound.state` before initializing with UCM. Harmless; fix with the kernel/ALSA state handling, not by disabling state persistence.
