# Imaglo development guidelines

## Before you start

- Read [README.md](README.md), [Docs/Product.md](Docs/Product.md), [Docs/Design.md](Docs/Design.md), and [Docs/Acceptance.md](Docs/Acceptance.md) first. Communicate with the user in Japanese.
- During design review, edit only the design documents unless the user explicitly requests implementation. Do not delete the original prototype. Treat [Docs/Backlog.md](Docs/Backlog.md) as a list of proposals, not approved requirements.
- Distinguish goals, open questions, and agreed decisions. Do not assume a particular technology or that existing code will be reused.

## Privacy and version control

- Use Git to track document history instead of keeping separate copies of earlier versions. Write commit messages in English.
- Do not record personal names, email addresses, machine-specific paths, real user data, credentials, or private project names. Use temporary data for tests.
- Never send images or file paths to external services.
- Before committing, review the diff, verify both the author and committer identities, and inspect any image metadata.
- Publish only when explicitly requested and only from a verified branch.

## Code changes

These implementation and testing rules apply only when changing code.

- Before making changes, decide how to test expected behavior, cancellation, and event ordering.
- Keep UI code separate from file operations. Do not block the `MainActor` with directory enumeration or image decoding.
- Do not add a custom disk cache.
- Run `swift test` and clearly state which behaviors you have not verified on a real Mac.
