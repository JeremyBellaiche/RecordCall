# Security policy

## Supported versions

Only the latest release of RecordCall receives security fixes. Installed copies update
themselves, so the fix reaches you as a regular update.

## Reporting a vulnerability

Please do not open a public issue for a security problem.

Report it privately through
[GitHub's private vulnerability reporting](https://github.com/JeremyBellaiche/RecordCall/security/advisories/new)
("Report a vulnerability" in the repository's Security tab). Include:

- the RecordCall version (About window) and your macOS version,
- what an attacker can do and under which conditions,
- steps or a proof of concept to reproduce it.

You can expect a first answer within a week. Once a fix is released, the advisory is
published and credits you, unless you prefer to stay anonymous.

## Scope

RecordCall records and transcribes audio on your Mac and sends nothing to a server. Reports
of particular interest: access to recordings or transcripts by another app or user, a flaw
in the update mechanism (Sparkle feed, signatures), or a way to record without the
permissions macOS requires.

Vulnerabilities in dependencies (WhisperKit, Sparkle) are best reported to their own
projects; tell us too if RecordCall needs a new release to pick up the fix.
