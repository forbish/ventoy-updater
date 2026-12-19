# Security policy

Use **Security → Advisories → Report a vulnerability** when GitHub private vulnerability reporting is enabled. Otherwise, ask the maintainer for a private contact channel without disclosing details publicly.

Include the affected revision, OS and shell or PowerShell version, impact and a minimal reproduction using synthetic files. Redact credentials, signed URLs, host paths, disk identifiers, private manifests and lockfiles. Never upload a disk image or recovery directory.

## Trust boundaries

- Use a trusted host copy for scheduled runs, privileged operations and lockfiles. For manual portable Linux use, independently verify the updater, helper, parser and manifest before executing any of them as an ordinary user. Protect the scripts, manifest, lockfile, conversion receipts and recovery state. Do not run a USB copy as root or rely on a lockfile supplied by unknown media.
- The updater relies on publisher metadata or operator-approved hashes. A matching digest verifies the selected bytes. It cannot establish that the publisher or the OS image is trustworthy.
- The strict Ventoy configuration is writable. Verify it independently when custody changes and test intended boot paths on real firmware. See [Secure Boot](docs/recovery.md#secure-boot).
- Stop if disk identity, the enrollment certificate or recovery evidence is unexpected. Preserve the affected files privately and follow [the recovery notes](docs/recovery.md#space-and-recovery) before retrying.
