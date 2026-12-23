# Agent Guidelines

## Git Commits

- Make **atomic commits**: each commit should represent a single logical change that leaves the project building and passing tests.
- Do not bundle unrelated changes (e.g. feature work, refactors, formatting, and config changes) into the same commit.
- Run `zig build test` (and `zig build run` when behavior changes) before committing.
- Write concise, descriptive commit messages that explain what changed and why.

## Official Examples

- Official examples under `examples/` **must author all shaders in Hashed** (`.hd`) and compile them to SPIR-V using Hashed's own SPIR-V backend (`src/codegen_spirv.zig` / `hashed spirv`).
- Do **not** substitute GLSL/HLSL/WGSL shaders compiled via `glslc`/`glslangValidator` in official examples. If the Hashed SPIR-V backend lacks a feature needed by an example shader, implement that feature in `src/codegen_spirv.zig` first.
