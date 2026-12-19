# Contributing

KeeLocker is in early development. Open an issue for a bug or proposed change,
or submit a focused pull request with its behavior, regression evidence and
remaining limitations. Report vulnerabilities through [SECURITY.md](SECURITY.md),
not a public issue containing exploit details or secrets.

## Task tracking

Use GitHub Issues for public reports and proposals. Use [Backlog.md](https://github.com/MrLesk/Backlog.md)
for planned work that spans multiple steps or sessions. Link the issue in the
task and describe the intended outcome and testable acceptance criteria.
Small standalone fixes can skip the board. Keep secrets, real vault data and
private vulnerability details out of all task fields.

Tracking is optional for building and testing. Install the CLI with
`npm install -g backlog.md` if needed. Run these commands from the repository
root using the existing `backlog/config.yml`. Skip `backlog init` on a clone.

```sh
backlog task list --ready --plain
backlog board view
```

Use the CLI or MCP to create and update tasks. For example, in a fresh backlog
the first task is usually `TASK-1`. Use the ID printed by the create command.

```sh
backlog task create "Check the unlock screen" -l ui,tests --ac "Keyboard focus starts in the password field"
backlog task view TASK-1 --plain
backlog task edit TASK-1 -s "In Progress"
```

Move a task from **To Do** to **In Progress** when starting work. Check off
verified criteria and move it to **In Review** when ready for review. Use
**Done** once review is complete and all criteria pass.

Backlog checks recent local branches. Remote operations and automatic commits
are disabled. Coordinate task ownership across worktrees and check for duplicate
IDs before merging. Include relevant task files in the change.

Codex and Claude Code use the project MCP settings in `.codex/config.toml`
and `.mcp.json`. Both launch `backlog mcp start` from the project root and need
`backlog` on PATH. Open a new session in the trusted project and approve the
server if prompted.

## Branches and commits

Name work branches `<type>/<short-kebab-case-description>`, for example
`feat/browser-extension` or `fix/native-host-registration`. Choose the prefix
by the purpose of the change:

| Prefix | Change |
| --- | --- |
| `feat/` | New features |
| `fix/` | Bug fixes |
| `docs/` | Documentation |
| `refactor/` | Code restructuring without changing behavior |
| `test/` | Tests |
| `perf/` | Performance improvements |
| `build/` | Build tooling and dependencies |
| `ci/` | Continuous integration |
| `chore/` | Other maintenance |

Keep `main` as the integration branch. Name work branches after their task,
without agent prefixes such as `codex/`. This branch naming scheme is a project
convention; Conventional Commits defines commit messages rather than branch names.

Use Conventional Commits subjects: `<type>[optional scope]: <description>`,
for example `feat(browser): add login filling` or `fix: register Chromium native host`.
Use `!` after the type/scope for a breaking change and explain it in the commit body
with a `BREAKING CHANGE:` footer.

## Development

Start with the [build setup](README.md#build), [architecture](docs/architecture.md)
and [verification guide](docs/development.md). Preserve the native macOS design
in [DESIGN.md](DESIGN.md) and the `SwiftUI → VaultStore → VaultRepository` boundary.
Keep Rust DTOs and UniFFI calls inside the Swift adapter. The in-memory demo must
continue to work.

Use synthetic vaults and temporary copies. Never attach real passwords, key
files, decrypted exports or user vaults to issues, logs, tests or commits.
Document fixture provenance and use artificial credentials when adding cases.

Run the relevant focused tests first, then the checks required by the change:

```sh
cargo test --locked -p keelocker-core
cargo fmt --all -- --check
cargo clippy --locked -p keelocker-core --all-targets -- -D warnings
bash scripts/check-bindings.sh
python3 scripts/generate-notices.py --check
xcodebuild -project KeeLocker.xcodeproj -scheme KeeLocker -destination 'platform=macOS,arch=arm64' -derivedDataPath /tmp/keelocker-derived -only-testing:KeeLockerTests test
```

Use your host's command wrapper where required. Rust format/save changes also
need independent KeePassXC interoperability; UI and Touch ID changes need the
host checks described in the verification guide. Regenerate UniFFI artifacts
when changing exported APIs. Preserve the vendored patch and its regression
coverage when updating dependencies.

After dependency changes, run `cargo fetch --locked`, then
`python3 scripts/generate-notices.py` to regenerate
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). The generator uses cached,
locked sources and includes binding-generation dependencies. Review the notices
alongside the manifest and lockfile changes; do not edit the inventory by hand.

Include a regression that fails before a behavioral fix where practical.
Describe commands actually run and any skipped or blocked checks. Update the
relevant topic docs when changing an invariant. Keep per-run test counts and
machine timings in the pull request, not permanent documentation.

Contributions to KeeLocker's own code are made under the [MIT license](LICENSE).
Preserve third-party license and attribution notices.
