# Agent Guidelines

## Git Commits

- Make **atomic commits**: each commit should represent a single logical change that leaves the project building and passing tests.
- Do not bundle unrelated changes (e.g. feature work, refactors, formatting, and config changes) into the same commit.
- Run `zig build test` (and `zig build run` when behavior changes) before committing.
- Write concise, descriptive commit messages that explain what changed and why.
