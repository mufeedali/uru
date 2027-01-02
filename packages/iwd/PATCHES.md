# iwd patches

Fedora 45's iwd 3.12 SRPM plus these, applied by the spec's `%autosetup` in file-name order.

- **0001-0004** iwd 3.12 security and parser fixes (rrm beacon report overflow, HE capabilities
  off-by-one, FT MDE comparison, FTE sub-element underflow; oss-security 2026-08-02). Not in
  Fedora 45's 3.12-2 (a mass rebuild of 3.12-1). Source: Arch's iwd 3.12 build, verbatim, via
  Picnic. Drop: when the base iwd carries them.
- **0005** An empty quick scan is retried once (~200 ms) before the passive full scan, so Wi-Fi
  is back after resume without a ~10 s wait: the WCN7850 sometimes ends the quick scan's dwell
  early after resume and misses the AP. Source: Picnic. Drop: the condition is in its header.
