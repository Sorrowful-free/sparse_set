# Project instructions for agents

## Git commits

- Commit subject lines start with `- ` (literal dash-prefix), lowercase, imperative: `- fix generalized lifecycle review findings`. Follow `git log` style.
- Do not commit secrets or credentials.

## PGDECS addon

Agent instructions for work inside `addons/pgdecs/` live in `addons/pgdecs/AGENTS.md` — start with `addons/pgdecs/CHEATSHEET.md`. Validation: `godot --headless --path . --script res://addons/pgdecs/ecs/tests/run_composer_gates_headless.gd` → `failed: 0`.
