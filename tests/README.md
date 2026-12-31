# V13 acceptance checks

Run tests/check.py with Python 3 and tests/Parse.ps1 in Windows PowerShell 5.1. Neither launches the manager. Record OS, driver versions and outcomes for each manual check below. Hardware results are pending.

- Cancel preflight, select an unsigned or incompatible package, simulate a failed backup and verify that cleanup never begins.
- Reject unsupported hardware and shared drivers. Check the exported catalog and backup version before cleanup.
- Confirm that no scheduled task is created. After restart reject a different installer, then resume with the original file.
- Verify active version, error code, 2560×1600 modes, refresh rates, sleep, brightness, external display, games and Legion Space after restart.
- Test rollback with a missing catalog and a higher ranked installed driver. Require an unverified status until the intended version is active.
- Compare both update policy values before and after restoring settings, including initially absent values. Check Windows 11 Home and Pro separately.
