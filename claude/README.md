# Claude Code

<!-- codespaces-badge -->
[![Open in Codespaces](https://github.com/codespaces/badge.svg)](https://codespaces.new/flox/floxenvs?devcontainer_path=.devcontainer%2Fclaude%2Fdevcontainer.json)

Minimal Claude Code environment. `claude` starts Claude Code
through `flox-agent launch claude`, so every session loads the
agent plugins installed in the environment.

## Quick start

Activate directly:

```bash
flox activate -r flox/claude
claude
```

## Include in your project

Add to your `manifest.toml`, next to the agent plugins you want:

```toml
[include]
environments = [{ remote = "flox/claude" }]

[install]
agent-plugin-remotion.pkg-path = "agent-stacks/agent-plugin-remotion-dev-skills"
agent-plugin-remotion.pkg-group = "agent-plugin-remotion"
```

`claude` then starts with every plugin under
`$FLOX_ENV/share/agent-plugins`, from this environment and
any that include it. Check what it loaded with
`claude plugin list`.

## What is included

- `agent-stacks/claude-code` — Claude Code
- `flox/flox-agent` — the launcher that hands the
  environment's plugins to Claude Code

## How `claude` works

On activation the hook writes a small `claude` wrapper to
`$FLOX_ENV_CACHE/claude/bin` and puts that directory first on
`PATH`. The wrapper drops its own directory from `PATH` and
runs `flox-agent launch claude -- "$@"`. flox-agent finds
Claude Code by a `PATH` lookup, so without that step it would
find the wrapper again and loop.

Because the wrapper is on `PATH`, `claude` goes through
flox-agent everywhere the activation reaches: an interactive
shell, `flox activate -- claude`, and tmux panes or agent-deck
sessions started from an activated shell.

Under a launch of Claude Code the wrapper runs Claude Code
itself instead. flox-agent sets `AGENT_STACKS` and hands the
plugins down in `CLAUDE_CODE_PLUGIN_DIRS`, and when both are
set the wrapper runs the next `claude` on `PATH` (exit 127 if
there is none). That is the case when `flox-agent launch
claude` is run by hand, finds the wrapper first on `PATH` and
starts it as Claude Code, and when `claude` is typed in a
session's shell; launching again there would nest a second
launch in the first. A launch of another harness, such as
codex or agent-deck, hands down no Claude Code plugins, so
`claude` in its shells still launches.

Arguments go to Claude Code unchanged:

```bash
claude --version
claude plugin list
```

## First activation

The first time an environment that includes `flox/claude` is
activated in a terminal, the hook says what to do next, on
stderr:

```text
This environment starts Claude Code with 3 agent plugins: type 'claude'.
Run 'flox-agent list' to see what it loads.
```

The number is the count of agent plugins in the environment;
with none, the first line is
`This environment starts Claude Code: type 'claude'.`

The hint shows once per environment: after printing it, the
hook writes `$FLOX_ENV_CACHE/claude/hint-shown`, and a FloxHub
environment, a directory environment and the default
environment each have their own cache. Without a terminal on
stderr (`flox activate -- cmd` in a script, CI, an agent's
shell) the hook prints nothing and writes no marker, so the
hint still shows on the first activation in a terminal. The
hook runs when an activation starts, so a shell that joins an
activation already running does not print it either.

To see it again, delete the marker from an activated shell:

```bash
rm "$FLOX_ENV_CACHE/claude/hint-shown"
```

## See also

- [claude-demo](../claude-demo/) — interactive demo
- [agent-stacks](https://agent-stacks.org) — the agent plugin
  catalog
