# 0.1.0

First Wally manifest for `rbpaimon/rbagents`.

## Added

- `wally.toml`: name `rbpaimon/rbagents`, version `0.1.0`, license `MIT`, realm `shared`,
  published to the public Wally index.

## Removed

- Removed `.agents/git/` (`commits.md`, `workflows.md`): the agent coding IDE already imports these Git rules, so the local copy was redundant.
## Consumer impact

None at runtime: no source under `src/` changed. The package can now be described by Wally
tooling under the name above.
