# Working in Ventoy Updater

Read [CONTRIBUTING.md](CONTRIBUTING.md) for dependencies, design conventions and disk test requirements.

- On Linux, run `sh tests/run.sh` as an ordinary user. Keep simulated media and scratch on separate filesystems.
- On Windows, run `pwsh -NoProfile -File tests/windows.ps1` with PowerShell 7.3+ and PyYAML. Test shared manifest changes on both platforms.
- Use fixtures for routine tests. Keep privileged disk tests in disposable environments. Get explicit approval and verify the target before touching physical media.
- Keep private manifests, locks, device identifiers and signed URLs out of reports and commits.

## Agent skills

Follow the [issue tracker](docs/agents/issue-tracker.md), [triage labels](docs/agents/triage-labels.md) and [domain guidance](docs/agents/domain.md). Use the [handoff checklist](docs/agents/issue-tracker.md#finish-a-handoff) for delegated work.
