# Repository safety checks

The application is offline-first. It has no account, server, SQL database or
network entitlement. Server-side login, bot, cookie, HTTPS-header and password
hashing controls do not apply. Import sizes, schema validation, immutable recovery
documents, exclusive library access and explicit camera-write confirmations are
implemented in the application and covered separately by the Swift tests.

The Repository safety workflow checks pull requests and pushes to main:

- The tracked-path guard rejects common private camera/recovery and signing-data
  paths, including in a Git index when run locally. It allows ordinary source,
  documentation and synthetic JSON fixtures. It does not establish that every
  file is synthetic or detect arbitrary private data in innocently named files.
- Gitleaks scans reachable Git history with redacted output using a
  checksum-verified pinned release. No scan artifact or PR comment is uploaded.
  The scan detects supported secret patterns; it cannot prove that nothing
  sensitive is present. Never commit real camera files, backups or identifiers.
- GitHub dependency review checks dependency changes reported by the GitHub
  dependency graph for high or critical known vulnerabilities on pull requests.
  Dependabot is already configured for weekly Swift and Actions version updates.
  Swift has no external package dependency; the Linux preview also uses system
  GTK4, which requires OS/package-manager security updates outside these checks.
  The pinned scanner release also needs manual version/checksum review.

Run the path guard and its synthetic tests without network access:
```sh
python3 Scripts/test-tracked-private-data.py
python3 Scripts/check-tracked-private-data.py
```

Run a local secret check with a trusted, checksum-verified Gitleaks binary:
```sh
gitleaks git --redact=100 --no-banner --log-level=error --log-opts=HEAD .
```

These are repository checks, not full security certification; GitHub security
settings and required status checks are separate owner-controlled settings.
