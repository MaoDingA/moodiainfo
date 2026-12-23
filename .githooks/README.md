# Git hooks

`pre-commit` runs `moon check` so a build that doesn't pass never gets committed.

Install once per clone:

```bash
git config core.hooksPath .githooks
```
