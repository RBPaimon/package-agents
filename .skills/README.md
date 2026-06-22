# `.skills/` Index

Context-specific skills (how-to guides). The repository-wide architecture skill
(`agents-core`) currently lives in the root [`SKILLS.md`](../SKILLS.md). Anything
scoped to a particular context lives here as `.skills/{type}/{name}.md`. Load only
the file(s) relevant to your current task.

_No modular skills have been extracted yet._ When you add one, place it under the
appropriate `{type}/` folder and index it below, for example:

- `db/structure.md`
- `workflows/caching.md`
- `models/structure.md`
