# C23 Conformance Tests

Vendored pure-C23 test cases extracted from LLVM/Clang's `clang/test/C/C23` (licensed under Apache-2.0 WITH LLVM-exception).

## Layout

- `pass/` — 18 valid standard C23 source files (must compile with 0 diagnostics).
- `fail/` — 15 invalid standard C23 source files (must emit at least 1 diagnostic).
- `Inputs/` — auxiliary resource files referenced by `#embed` tests (e.g. `n3017.c`).

## Excluded upstream files

The following 4 files from `clang/test/C/C23` were excluded because they rely on Clang/GNU extensions rather than pure standard C23:

- `n2653.c` (`__builtin_constant_p`, `__extension__`)
- `n2975.c` (`__builtin_va_start`, `__builtin_types_compatible_p`, `__typeof__`)
- `n3037.c` (`__typeof__`, `__attribute__(...)`)
- `n3042.c` (`__attribute__((format(...)))`)

Note: `n2826.c` is placed in `pass/` because its `expected-error` annotation only applies to `-std=c17`; under C23 it is a valid program.

## Running

The suite runs automatically as part of:

```sh
zig build test
```

You can also run an individual file directly:

```sh
zig-out/bin/hashed c tests/c23/pass/n2819.c
zig-out/bin/hashed c tests/c23/fail/n3030.c
```
