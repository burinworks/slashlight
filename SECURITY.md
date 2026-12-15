# Security policy

Slashlight runs with Accessibility and Screen Recording permissions and executes commands you configure, so security reports matter.

## Reporting a vulnerability

Please **do not open a public issue**. Use [GitHub private vulnerability reporting](https://github.com/burinworks/slashlight/security/advisories/new) instead. Include:

- what an attacker can do, and what they need first (local access, a malicious extension, a crafted file…);
- steps to reproduce;
- the Slashlight and macOS versions.

You'll get a reply within 7 days. Fixes for confirmed issues ship in a patch release, and you get credit in the advisory if you want it.

## Scope

In scope:

- the app;
- `SlashlightKit` and `SlashlightSDK`;
- the release workflow.

External extensions and Raycast script commands run in a macOS sandbox. They do **not** get the Accessibility, Screen Recording or Automation access you gave Slashlight, they don't see your shell's environment variables, and they can't read files Slashlight has open. By default they reach no network and no folder in your home folder except their own. Each one lists what it needs (network hosts, folders, running other programs), and Slashlight shows you that list before the first run and again when an update asks for more. An extension you allow can still misuse what you allowed, so only approve permissions that make sense for what it does. [Extension permissions](docs/extension-permissions.md) describes each permission and how it is enforced. A way out of the sandbox, or past the permission prompt, is a vulnerability: please report it.

## How the project checks itself

| Check | Workflow | Looks for |
|---|---|---|
| CodeQL | `codeql.yml` | Bugs and unsafe patterns in the Swift code |
| zizmor | `security.yml` | Unsafe GitHub Actions workflows: unpinned actions, leaked tokens, template injection |
| TruffleHog | `security.yml` | Secrets committed to the repository |
| OSV-Scanner | `security.yml` | Known vulnerabilities in `Package.resolved`, weekly and on every push |
| Dependency review | `security.yml` | Pull requests that add a vulnerable dependency |

All third-party actions are pinned to a commit SHA, and Dependabot waits 7 days before proposing a new version.

## Supported versions

Only the latest release gets security fixes.
