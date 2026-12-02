# Scripts

Scripts are grouped by their use:

- `box/` — installable OpenCode microsandbox wrapper for end users.
- `vm/` — QCOW2 VM creation and boot-smoke testing.
- `ci/` — fast repository/configuration validation run by the build workflow.

Run scripts from the repository root unless their help text says otherwise. New
scripts should be placed by responsibility rather than added to the `scripts/`
root. If a script resolves repository paths, it must not assume that it is one
directory below the repository root.
