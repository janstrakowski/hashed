# Hashed Language Reference

> **Snapshot Version:** Commit `b14a06e` (`b14a06e53e762f3a25f339e59dc3b449d7a3b3a76dd04607a9d83fdb14fb46bc`)  
> **Commit Date:** 2026-12-25  
> **Commit Summary:** *Port examples/dice completely to pure Hashed and remove C renderer/protocol files*  
>
> **Note:** Hashed is in early development. This reference documents the language as implemented at commit `b14a06e` and is versioned by commit rather than updated on every individual change.

---

## 1. Overview

Hashed (`.hd`) is an expression-oriented systems and shader programming language with:

- **Failure-driven control flow** (`if`, `check`, `fail`, `logic`, propagating calls `f[...]`, panicking calls `f(...)`)
- **Lexically scoped compile-time evaluation** (`! expr`) and top-level **`build { ... }`** blocks
- **Directory-based modules** with integrated C23 interop (`.c` files as child modules)
- **Multiple execution/compilation targets**:
  - Tree-walking interpreter (`hashed run`)
  - Native Linux x86_64 ELF64 compiler (`hashed <path>`, `hashed build <path>`)
  - SPIR-V 1.3 GPU shader compiler (`hashed spirv`)
  - Built-in C23 compiler (`hashed c`)

---

## 2. Lexical Structure

### 2.1 Comments and Whitespace

- Whitespace characters: space (`' '`), tab (`'\t'`), carriage return (`'\r'`), newline (`'\n'`).
- Line comments start with `//` and extend to the end of the line. Block comments are not supported.

### 2.2 Identifiers

Identifiers follow Unicode `XID_Start` / `XID_Continue` rules (ASCII letters, `_`, and common Unicode letter blocks for the start; plus ASCII digits and combining marks for continuation). Example: `café`, `foo_bar`, `_x1`.

### 2.3 Keywords

All 25 reserved keywords:

| Category | Keywords |
| --- | --- |
| Declarations & assignment | `const`, `var`, `set`, `proc` |
| Control flow | `if`, `else`, `loop`, `return`, `break`, `continue`, `escape` |
| Failure & checking | `logic`, `check`, `assert`, `fail`, `panic` |
| Build & linking | `build`, `link`, `include` |
| Logical / bitwise ops | `and`, `or`, `xor`, `not` |
| Boolean literals | `true`, `false` |

### 2.4 Integer Literals

Integer literals are parsed as `i128` in the frontend/interpreter (64-bit signed/unsigned in x86_64 codegen).

| Base | Syntax | Notes |
| --- | --- | --- |
| Decimal | `[0-9]+` | Standard base-10 |
| Binary | `0b[01]*` | Empty digits (`0b`) evaluates to `0` |
| Octal | `0o[0-7]*` | Empty digits (`0o`) evaluates to `0` |
| Hexadecimal | `0x[0-9A-F]*` | **Uppercase `A`–`F` only.** Empty digits (`0x`) evaluates to `0`. `0xFa` lexes as `0xF` followed by identifier `a`. |

### 2.5 Floating-Point Literals

Floating-point literals are parsed as IEEE 754 `f64` (`f32` in SPIR-V shaders).

- **Decimal float:** `[0-9]+.[0-9]+` with optional lowercase exponent `e[0-9]*`. An empty exponent (`1.5e`) defaults to exponent `1` (`1.5 * 10^1 = 15.0`).
- **Hexadecimal float:** `0x[0-9A-F]+.[0-9A-F]+p[0-9A-F]*` (uppercase hex digits, lowercase `p`, base-2 exponent in hex). An empty exponent (`0x1.8p`) defaults to `1` (`1.5 * 2^1 = 3.0`).

### 2.6 String Literals, Escapes, and Interpolation

Strings are delimited by double quotes `"..."` and support `${expr}` interpolation (including nested `{ ... }` blocks inside interpolated expressions).

```hashed
const name = "Hashed";
const msg = "Hello, ${name}! 1 + 2 = ${1 + 2}";
```

Supported escape sequences:

| Escape | Value |
| --- | --- |
| `\a` | `0x07` (bell) |
| `\b` | `0x08` (backspace) |
| `\e` | `0x1B` (escape) |
| `\f` | `0x0C` (form feed) |
| `\n` | `0x0A` (newline) |
| `\r` | `0x0D` (carriage return) |
| `\t` | `0x09` (tab) |
| `\v` | `0x0B` (vertical tab) |
| `\\` | `\` |
| `\"` | `"` |
| `\0` | `0x00` (NUL) |
| `\$` | `$` (prevents `${...}` interpolation) |
| `\{HEX}` | UTF-8 encoded Unicode scalar value using uppercase hex digits (`\{41}` = `'A'`, `\{}` = `0x00`) |

### 2.7 Operators and Punctuation

Operators: `*`, `/`, `%`, `+`, `-`, `->`, `==`, `!=`, `<`, `>`, `<=`, `>=`, `=`, `!`, `^`, `.`, `&`.  
Punctuation: `:`, `;`, `,`, `(`, `)`, `[`, `]`, `{`, `}`.

---

## 3. Values, Types, and Type Annotations

### 3.1 Value Kinds

In the interpreter (`src/value.zig`), every value has one of the following runtime tags (returned as a string by `type_of(v)`):

| Tag | Description |
| --- | --- |
| `unit` | Empty value `()` |
| `int` | Signed 128-bit integer in interpreter; 64-bit integer in x86_64 codegen |
| `float` | 64-bit IEEE 754 float (`f32` in SPIR-V) |
| `bool` | `true` or `false` |
| `string` | UTF-8 byte slice |
| `tuple` | Ordered sequence of values `(a, b, ...)` |
| `slice` | Slice value |
| `struct` | Named field collection `(a = 1, b = 2)` |
| `ref` | Reference produced by `&expr` |
| `multi_ptr` | Multi-item pointer value |
| `builtin` | Built-in procedure |
| `proc` | User-defined procedure (with lexical closure in interpreter) |

### 3.2 Type Annotation Syntax

Type annotations can appear on `const`, `var`, procedure parameters, and procedure return lists. Currently, annotations are parsed and stored in the AST; the interpreter is dynamically typed, while the x86_64 and SPIR-V backends inspect type names (such as `float`/`f64`/`f32`) for ABI and instruction selection.

Supported type annotation forms:

- Simple identifier: `int`, `float`, `bool`, `string`, `ptr`, `any`, `struct`, `tuple`, `type`
- Reference: `&T`
- Slice: `T[]`
- Fixed-size array: `T[N]`
- Multi-item pointer: `T[&]`
- Type-procedure application: `List(int)`, `Map(string, int)`
- Comptime type expression: `! List(string)`
- Procedure signature: `int, int -> int, int` or `a: int -> r: int`
- Parenthesized type expression: `(T)`

---

## 4. Declarations and Assignment

### 4.1 Immutable (`const`) and Mutable (`var`) Bindings

```hashed
const x = 10;
const y: int = 20;

var count = 0;
var uninit: int;          // valid: var requires either a type or an initializer
```

- `const` bindings require `= value` and cannot be reassigned.
- `var` bindings require at least a type annotation or an initial value. Reading an uninitialized `var` raises an error.
- Re-declaring a name in the same scope overwrites the binding in that scope; inner blocks shadow outer scopes.

### 4.2 Destructuring (Multi-Declarations)

Tuples and structs can be unpacked into multiple bindings (by position):

```hashed
const q, r = divmod[17, 5];
var a, b = (1, 2);
```

### 4.3 Assignment

Mutable variables can be updated with either `set` or bare assignment:

```hashed
set count = count + 1;
count = count + 1;
set a, b = (b, a);
a, b = (b, a);
```

> **Note:** Inside parentheses `(...)`, `ident = expr` is parsed as a **struct literal field**, not an assignment.

---

## 5. Expressions and Operators

### 5.1 Operator Precedence (Highest to Lowest)

| Precedence | Operators | Description |
| --- | --- | --- |
| 1 | `expr(...)`, `expr[...]`, `expr.field` | Calls, indexing, field access (left-to-right) |
| 2 | `!`, `logic`, `check`, `not`, `-`, `+`, `&` | Prefix / unary operators (right-to-left; `!` parses a full expression) |
| 3 | `*`, `/`, `%` | Multiplicative (left-to-right) |
| 4 | `+`, `-` | Additive / string concatenation (left-to-right) |
| 5 | `==`, `!=`, `<`, `>`, `<=`, `>=` | Comparisons (left-to-right) |
| 6 | `and` | Logical / bitwise AND (left-to-right) |
| 7 | `or`, `xor` | Logical / bitwise OR and XOR (left-to-right) |
| 8 | `=`, `set`, `const`, `var`, `return`, `break`, `continue`, `escape`, `assert`, `fail`, `panic`, `proc`, `build` | Statement-level expressions |

### 5.2 Arithmetic and String Operators

- `+`, `-`, `*`, `/` operate on `int` and `float`. Mixing `int` and `float` promotes to `float` in the interpreter.
- `+` also concatenates two `string` values.
- `%` computes integer remainder (`@rem`).
- Division (`/`) or modulo (`%`) by zero produces a **failure** (not an immediate crash if caught via `if`, `logic`, or propagating call `[...]`).
- Unary `-` negates `int` or `float`; unary `+` is identity on `int` or `float`.

### 5.3 Logical and Bitwise Operators

`and`, `or`, `xor`, and `not` are overloaded by operand type:

- On `bool`: logical AND (short-circuiting), OR (short-circuiting), XOR, and NOT.
- On `int`: bitwise AND (`&`), OR (`|`), XOR (`^`), and bitwise NOT (`~`).

### 5.4 Comparisons

- `==` and `!=` perform structural equality across all value kinds.
- `<`, `>`, `<=`, `>=` compare numeric values (`int` and/or `float`).

### 5.5 Compound Literals, Field Access, References, and Indexing

- **Unit:** `()`
- **Tuple:** `(1, 2, 3)` or single-element with trailing comma `(1,)`. Trailing commas are allowed.
- **Struct literal:** `(x = 10, y = 20)` (trailing comma allowed). Struct syntax takes precedence over assignment inside `(...)`.
- **Field access:** `s.x` reads named field `x` from a struct (or module namespace).
- **Reference:** `&expr` creates a reference value.
- **Indexing:** `target[key]`
  - On `tuple`, `slice`, `multi_ptr`: integer index with bounds check (panics on out-of-bounds).
  - On `string`: integer index returning the byte value as `int` (bounds-checked).
  - On `struct`: string key (field name) or integer index (field position).
  - Disambiguation: `x[arg]` is treated as indexing when `x` is not callable and there is a single positional argument; otherwise it is a propagating procedure call.

### 5.6 Blocks

Blocks `{ e1; e2; e3 }` introduce a new lexical scope and evaluate to the value of their last expression (or `()` if empty). Semicolons separate expressions inside a block; a trailing semicolon is optional.

---

## 6. Control Flow

### 6.1 Failure-Based `if` / `else`

In Hashed, `if` branches on **success vs. failure**, *not* on `bool`:

- If the condition expression **succeeds** (no failure flow), the `then` block runs.
- If the condition expression **fails**, the `else` block runs (or `()` is returned if there is no `else`).

To branch on a boolean condition, use `check (cond)`:

```hashed
const label = if check (x > 0) {
    "positive"
} else if check (x == 0) {
    "zero"
} else {
    "negative"
};

const safe = if divmod[10, 0] { 1 } else { 99 }; // evaluates to 99
```

> **Backend note:** In the x86_64 backend, `if cond { ... }` also supports direct boolean/integer comparison conditions as well as `check (...)`.

### 6.2 Loops

`loop { ... }` repeats indefinitely until exited by `break`, `escape`, `return`, or failure. A `loop` is an expression whose value is the value passed to `break` (or `()`).

### 6.3 Multi-Level Jumps (`break`, `continue`, `escape`)

`break`, `continue`, and `escape` accept zero or more `^` modifiers to target enclosing constructs:

- `break [value]`: exit innermost `loop` with `value` (default `()`).
- `break^ [value]`: exit the enclosing `loop` one level up (`^^` = two levels up, etc.).
- `continue`, `continue^`, ...: jump to the next iteration of the target `loop`.
- `escape [value]`, `escape^ [value]`, ...: exit the innermost (or N-th enclosing) `{ ... }` block with `value`.

```hashed
const found = loop {
    loop {
        break^ 77;   // breaks the outer loop with value 77
    };
};
```

### 6.4 `return`

- `return;` returns `()`.
- `return expr;` returns a single value.
- `return a, b, c;` returns multiple values (packed as a tuple, or as a struct if the procedure has named return values).

---

## 7. Procedures and Calls

### 7.1 Procedure Definitions

Procedures are first-class values. Both anonymous and named forms are supported:

```hashed
// Anonymous procedure
const add = proc (a: int, b: int) -> int {
    return a + b;
};

// Parameterless procedure
const lazy = proc { return 42; };

// Named procedure (desugars to `const divmod : ... = proc ...`)
proc divmod(a: int, b: int) -> q: int, r: int {
    check (b != 0);
    return a / b, a % b;
}
```

- When a procedure declares multiple **named** return values (`-> q: int, r: int`), the interpreter wraps the returned tuple into a struct with those field names (`res.q`, `res.r`), which can also be positionally unpacked (`const q, r = divmod[17, 5];`).
- In the interpreter, procedures capture their enclosing lexical environment (closures).

### 7.2 Call Syntax and Named Arguments

Arguments may be passed positionally, by parameter name (`name = value`), or mixed (named arguments bind first, then positional arguments fill remaining parameter slots in order):

```hashed
const q, r = divmod[b = 4, 13];   // a = 13, b = 4
```

There are two call forms:

- **Panicking call `f(args)`:** If `f` fails, the program immediately panics.
- **Propagating call `f[args]`:** If `f` fails, the failure propagates to the caller (or is caught by `if` / `logic`).

---

## 8. Failure Handling, `logic`, `check`, `assert`, and `panic`

| Construct | Behavior |
| --- | --- |
| `fail` / `fail expr` | Raises a failure flow with `expr` (default `"failure"`). |
| `check expr` | If `expr` evaluates to `false`, raises a failure (`"check failed"`); if `true`, yields `true`. |
| `logic expr` | Evaluates `expr` and yields `true` if it succeeds or `false` if it fails. |
| `assert cond` / `assert cond, msg` | Syntax sugar for `assert(cond[, msg])`. Fails if `cond` is `false` (panics if not propagated). |
| `panic` / `panic msg` | Syntax sugar for `panic([msg])`. Immediately aborts execution with an error message on stderr. |

---

## 9. Compile-Time Evaluation and `build` Blocks

Programs execute in three phases:

1. **Linking directives:** Top-level `link` and `include` directives are processed.
2. **`build { ... }` blocks:** All top-level `build { ... }` blocks run at compile time in an isolated environment (child modules' build blocks run before their parent's). `log(msg)` records build messages to stderr with a `[build]` prefix.
3. **Comptime pass (`! expr`):** All `! expr` nodes are evaluated at compile time and cached before runtime execution begins.

### 9.1 `!` Scope Inheritance Rules

- Within the **same block**, subsequent `!` expressions inherit bindings defined by earlier `!` expressions.
- **Inner blocks/expressions** inherit comptime bindings from enclosing blocks, but bindings defined inside an inner block **do not leak** back out.

```hashed
const outer = {
    ! const a = 10;
    const inner = {
        ! const a = a + 5;   // inherits a = 10, shadows with 15
        escape ! a;          // 15
    };
    const from_outer = ! a;  // still 10
    (inner, from_outer)
};
```

### 9.2 `link` and `include` Directives

Top-level file directives declare external libraries:

```hashed
link "libvulkan.so.1";
link "libc.so.6";
include "libfoo.a";
```

- `link` loads/records a shared library (string literal or identifier).
- `include` records a static archive.

---

## 10. Modules and C23 Interoperability

### 10.1 Module Loading

Hashed supports both single-file and directory modules:

- **File module (`foo.hd`):** Module name is the filename stem (`foo`).
- **Directory module (`dir/`):**
  - Module name is the directory basename (`dir`).
  - Optional `module.hd` serves as the directory's entry source.
  - Every sibling `*.hd` file, `*.c` file, and subdirectory (excluding dot-prefixed entries) is automatically loaded as a child module, sorted alphabetically, and bound by name into the parent module's namespace.
  - A child module's non-builtin top-level bindings are exported as a struct accessible via `child.symbol`.

### 10.2 Built-in C23 Interop

- Any `.c` file inside a directory module is compiled by Hashed's built-in C23 compiler (`src/c_compiler.zig`) and exposed as a child module struct.
- Standalone inspection is available via `hashed c <file.c>`.

---

## 11. CLI and Compiler Backends

### 11.1 CLI Commands (at commit `b14a06e`)

```text
hashed <path> [-o <out>]      Compile a Hashed file or directory module to a Linux x86_64 binary
hashed build <path>           Execute global build { ... } blocks and compile
hashed run <path>             Run a Hashed file or directory module in the interpreter
hashed tokens <path>          Print lexer tokens (file or module.hd)
hashed ast <path>             Print parsed AST for file or module tree
hashed spirv <path> [-o <out.spv>] [--stage compute|vertex|fragment] [--entry <proc>]
                              Compile a Hashed shader/module to SPIR-V 1.3
hashed c <file.c>             Invoke the built-in C23 compiler on a C source file
```

### 11.2 Linux x86_64 ELF64 Backend (`src/codegen_x64.zig`)

- Emits a standalone Linux x86_64 ELF64 executable directly (no external assembler or linker required).
- Supports dynamic linking (`dlopen`, `dlsym`, `dlclose`, `calloc` via GOT/dynamic section) when shared libraries or `alloc_buf` are used.
- Uses System V AMD64 calling conventions (including XMM float ABI via `dynlib_call_f64` and float-typed procs).
- Supports dynamic stack frames, RW global slots for top-level `const` bindings accessible from procedures and C callbacks, and `proc_ptr(name)` for passing Hashed procedures as C function pointers.

### 11.3 SPIR-V 1.3 Shader Backend (`src/codegen_spirv.zig`)

- Compiles Hashed shader procedures directly to SPIR-V 1.3 binary modules (`OpCapability Shader`, `GLSL.std.450`).
- Supported execution models (`--stage`): `vertex`, `fragment`, `compute`.
- Supports `f32`, `i32`, `u32`, `bool`, `vec2`/`vec3`/`vec4`, `mat2`/`mat3`/`mat4`, push constant blocks (`push_mat4`, `push_vec4`), location-decorated stage inputs/outputs (`in_*`, `out_*`), built-ins (`set_position`, `vertex_index`, `frag_coord`, `discard_frag`), structured control flow (`if`/`else`, `loop`/`break`/`continue`), and GLSL math intrinsics.

---

## 12. Built-in Functions Reference

### 12.1 Core & Interpreter Builtins (`src/eval.zig`)

Available in the global environment of the interpreter (and where noted, in the x86_64 backend):

| Builtin | Signature | Description |
| --- | --- | --- |
| `print` | `print(value, ...)` | Formats and writes values to stdout. |
| `println` | `println(value, ...)` | Formats and writes values to stdout followed by `\n`. |
| `len` | `len(value) -> int` | Returns byte length of `string`, element count of `tuple`, or field count of `struct`. |
| `type_of` | `type_of(value) -> string` | Returns runtime value kind name (interpreter). |
| `log` | `log(message)` | Logs `[build] <message>` to stderr and records it in build logs. |
| `assert` | `assert(cond[, message])` | Fails if `cond` is `false`. |
| `panic` | `panic([message])` | Prints `panic: <message>` to stderr and aborts. |
| `syscall` | `syscall(num, a1..a6) -> int` | Direct Linux x86_64 kernel `syscall` instruction (up to 6 args). |
| `vec2`, `vec3`, `vec4` | `vecN(x, ...)` | Constructs an N-component vector (tuple in interpreter, vector in SPIR-V). |
| `mat2`, `mat3`, `mat4` | `matN(c0, ...)` | Constructs an N×N column-major matrix. |
| `compile_spirv` | `compile_spirv(proc[, stage]) -> struct` | Compiles a proc to SPIR-V 1.3 at compile/run time; returns `(backend, stage, word_count, byte_len, proc)`. |
| `compile_x64` | `compile_x64([target]) -> struct` | Returns x86_64-linux ELF64 target metadata struct. |
| `dispatch_compute` | `dispatch_compute(shader, input) -> tuple` | Evaluates a compute shader proc over each element of `input` (interpreter). |
| `link_lib` | `link_lib(name) -> int` | Opens and records a shared library; returns handle index. |
| `include_lib` | `include_lib(name)` | Records a static library name. |
| `dynlib_open` | `dynlib_open(path) -> int` | Opens a shared library (`dlopen`); fails if not found. |
| `dynlib_sym` | `dynlib_sym(handle, name) -> int` | Resolves a symbol address (`dlsym`); fails if not found. |
| `dynlib_call` | `dynlib_call(fn_ptr, a0..a5) -> int` | Calls a C ABI function pointer with integer/pointer/string arguments. |
| `dynlib_close` | `dynlib_close(handle)` | Closes a dynamic library handle (`dlclose`). |
| `alloc_buf` | `alloc_buf(size) -> ptr` | Allocates a zero-initialized raw byte buffer (`calloc` in x64). |
| `read_u8`, `read_i32`, `read_u32`, `read_u64`, `read_f32` | `read_*(ptr)` | Reads a typed value from raw memory address `ptr`. |
| `write_u8`, `write_i32`, `write_u32`, `write_u64`, `write_f32` | `write_*(ptr, val)` | Writes a typed value to raw memory address `ptr`. |
| `memcpy_raw` | `memcpy_raw(dst, src, len)` | Copies `len` bytes from `src` (pointer or string) to `dst`. |
| `read_stdin` | `read_stdin([max_bytes]) -> string` | Reads up to `max_bytes` (default 65536) from stdin. |
| `write_hex` | `write_hex(ptr, len)` | Prints `len` bytes at `ptr` as lowercase hex followed by `\n`. |
| `proc_ptr` | `proc_ptr(proc) -> ptr` | Returns the native function pointer address of a Hashed procedure (x64 backend; returns `0` in interpreter). |

### 12.2 Additional x86_64 Backend Builtins (`src/codegen_x64.zig`)

| Builtin | Signature | Description |
| --- | --- | --- |
| `dynlib_call_f64` | `dynlib_call_f64(fn_ptr, a0..a3) -> float` | Calls a C ABI function taking up to 4 `double` args in `xmm0..xmm3` and returning `double` in `xmm0`. |
| `to_int` | `to_int(x) -> int` | Truncates `f64` to 64-bit signed integer (`cvttsd2si`). |
| `to_float` | `to_float(x) -> float` | Converts 64-bit integer to `f64` (`cvtsi2sd`). |
| `sext32` | `sext32(x) -> int` | Sign-extends 32-bit `eax` to 64-bit `rax` (`movsxd`). |
| `read_i16`, `read_f64` | `read_*(ptr)` | Reads signed 16-bit int or 64-bit float from `ptr`. |
| `write_i16`, `write_f64` | `write_*(ptr, val)` | Writes 16-bit int or 64-bit float to `ptr`. |

### 12.3 SPIR-V Shader Intrinsics (`src/codegen_spirv.zig`)

| Category | Intrinsics |
| --- | --- |
| Stage Inputs | `in_f32(loc)`, `in_vec2(loc)`, `in_vec3(loc)`, `in_vec4(loc)` |
| Stage Outputs | `out_f32(loc, val)`, `out_vec2(loc, val)`, `out_vec3(loc, val)`, `out_vec4(loc, val)` |
| Built-in Stage I/O | `set_position(vec4)`, `vertex_index()`, `frag_coord()`, `discard_frag()` |
| Push Constants | `push_mat4(slot)`, `push_vec4(slot)` |
| Constructors | `vec2(...)`, `vec3(...)`, `vec4(...)`, `mat2(...)`, `mat3(...)`, `mat4(...)`, `u32(lit)` |
| Conversions & Bit Ops | `to_int(x)`, `to_float(x)`, `shr(a, b)`, `bit_and(a, b)`, `select(cond, t, f)` |
| Linear Algebra & Derivatives | `dot(a, b)`, `mul_mat_vec(m, v)`, `scale_vec(v, s)`, `fwidth(x)` |
| GLSL.std.450 Math | `normalize`, `reflect`, `pow`, `sqrt`, `length`, `clamp`, `smoothstep`, `mix`, `max`, `min`, `abs`, `floor`, `fract` |
