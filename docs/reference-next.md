# Hashed Language & Standard Library Reference (Theoretical Next Specification)

> **Status:** Theoretical Design Specification (`next`)  
> **Note:** This document specifies the redesigned next-generation version of Hashed. It does **not** replace `docs/reference.md`, which documents the current implementation at commit `b14a06e`.

---

## Contents

### Part I: Language Specification
1. [Overview](#1-overview)
2. [Execution Model, Bytecode VM, and Invocation Modes](#2-execution-model-bytecode-vm-and-invocation-modes)
3. [Lexical Structure](#3-lexical-structure)
4. [Type System, Inheritance, and Capabilities](#4-type-system-inheritance-and-capabilities)
5. [Associated Constants, Uniform Access, and Operator Overloading](#5-associated-constants-uniform-access-and-operator-overloading)
6. [Declarations, Overloading, Initialization, and Mutability](#6-declarations-overloading-initialization-and-mutability)
7. [Expressions and Operators](#7-expressions-and-operators)
8. [Control Flow and `Cond`](#8-control-flow-and-cond)
9. [Procedures and Calls](#9-procedures-and-calls)
10. [Failure Handling, `fail`, `check`, `logic`, `assert`, and `panic`](#10-failure-handling-fail-check-logic-assert-and-panic)
11. [Compile-Time VM, `build` Blocks, and Type API](#11-compile-time-vm-build-blocks-and-type-api)
12. [Modules, `nostdlib`, and C23 Interoperability](#12-modules-nostdlib-and-c23-interoperability)
13. [Binary Format, ELF Sections, `binfmt_misc`, and Backends](#13-binary-format-elf-sections-binfmt_misc-and-backends)

### Part II: Standard Library & Vendors
14. [Standard Library Packaging & Layout (`std`)](#14-standard-library-packaging--layout-std)
15. [Core `std` Modules](#15-core-std-modules)
16. [Vendored Ecosystem Libraries (`vendor`)](#16-vendored-ecosystem-libraries-vendor)

---

## 1. Overview

Hashed (`.hd`) is an expression-oriented systems, metaprogramming, and GPU shader language designed around a small set of orthogonal mechanisms:

- **Bytecode-driven compile-time and runtime VM** with architecture-independent ELF bytecode executables (via Linux `binfmt_misc`) and ahead-of-time lowering to native Linux x86_64 ELF64 and SPIR-V 1.3.
- **Unified type inheritance** covering numeric hierarchies (`Int`, `UInt`, `SInt`, `Float`), allocation capabilities (`Stack`, `Heap`), truthiness (`Cond`), initialization (`Init`), and all overloadable operators (`Call`, `Assign`, `ImplicitCast`, arithmetic, comparisons, etc.) — with **no implicit fat pointers**.
- **Uniform associated constants** (`T::c`, `v.:c`, `v.f`, `v.m(...)`) powering struct fields, methods, and operator dispatch.
- **Type-disambiguated `(name, type)` bindings** without mutability coloring in the type system (`const` is enforced via static checks and runtime read-only memory traps).
- **Valueless failure propagation** integrated with `Cond`-aware `if`, low-precedence `check`, immediate `fail`, and panicking `assert`.
- **Single-artifact ELF shared libraries** embedding compile-time bytecode and type metadata in non-allocatable ELF sections alongside native machine code.

---

## 2. Execution Model, Bytecode VM, and Invocation Modes

### 2.1 Hashed Virtual Machine (VM)

All compile-time execution (`! expr`, `build { ... }`, type construction, module registration) is compiled to **Hashed bytecode** and executed on the **Hashed VM** rather than tree-walking an AST.

Runtime programs may also target the Hashed VM directly, producing architecture-independent ELF bytecode binaries executable directly on Linux via `binfmt_misc`, or be lowered ahead of time to native machine code or SPIR-V shaders.

### 2.2 Path Mode vs. Project Mode

The compiler operates in one of two modes depending on how it is invoked:

| Mode | Invocation | Root Module | Comptime VM IO | Default Output | C23 Headers |
| --- | --- | --- | --- | --- | --- |
| **Path Mode** | `hashed <path>` | `<path>` (file or directory) | Unrestricted host access | Current dir / `-o <out>` | Host + C23 headers |
| **Project Mode** | `hashed` (no path) | `<git-root>/src` | Sandboxed to `<git-root>` as `/` | `<git-root>/bin` | **C23 standard headers only** |

#### Project Mode Rules
1. **Git repository required:** Invoking `hashed` without a path requires the current working directory to be inside a Git repository.
2. **Root module:** `<git-root>/src` is the root module of the project.
3. **Virtual filesystem root (`/`):** The compile-time VM maps `<git-root>` to the absolute filesystem root `/`. For example, `/src` refers to `<git-root>/src` and `/bin` refers to `<git-root>/bin`. All path operations are canonicalized; no compile-time code may read, write, or traverse outside `/`.
4. **Output directory:** Compiled executables are placed in `/bin` (`<git-root>/bin`) by default.
5. **Hermetic C23 environment:** In project mode, the built-in C23 compiler is provisioned exclusively with the C23 standard library headers and nothing else from the host filesystem.

---

## 3. Lexical Structure

### 3.1 Whitespace and Comments

- **Whitespace:** Any Unicode character with the `White_Space` property.
- **Line comments:** `//` through end of line.
- **Block comments:** `/* ... */`. Block comments **nest** (`/* outer /* inner */ outer */`).

### 3.2 Identifiers and the Drop Placeholder `_`

- Identifiers follow Unicode `XID_Start` / `XID_Continue` rules.
- **Standalone `_` is disallowed as an identifier.** `_` is a special drop/sink placeholder used to discard a value (e.g., `_ = expr;`, `const a, _ = f();`).
- Identifiers *containing* underscores (such as `_tmp`, `foo_bar`, `__id`) are valid identifiers.

### 3.3 Contextual Keywords

Hashed has **no globally reserved keywords**. Keywords (`const`, `var`, `set`, `proc`, `if`, `else`, `loop`, `return`, `break`, `continue`, `escape`, `logic`, `check`, `assert`, `fail`, `panic`, `build`, `link`, `include`, `nostdlib`, `and`, `or`, `xor`, `not`, `true`, `false`, etc.) **take precedence in syntactic positions where they can grammatically be used**. In all other positions — such as after `.`, `::`, `.:`, or where the keyword is not valid syntax — they lex and parse as ordinary identifiers.

### 3.4 Numeric Literals

- **Integers:** Decimal (`[0-9]+`), binary (`0b[01]*`), octal (`0o[0-7]*`), hexadecimal (`0x[0-9A-F]*`, uppercase `A`–`F`).
- **Floats:** Decimal (`[0-9]+.[0-9]+(e[0-9]*)?`) and hexadecimal (`0x[0-9A-F]+.[0-9A-F]+p[0-9A-F]*`).
- Numeric literals carry unsized compile-time literal types (`IntLit`, `FloatLit`) that implicitly cast to any concrete numeric type able to represent them.

### 3.5 String Literals and Interpolation

Strings are delimited by `"..."` and support escape sequences (`\a`, `\b`, `\e`, `\f`, `\n`, `\r`, `\t`, `\v`, `\\`, `\"`, `\0`, `\$`, `\{HEX}`).

String interpolation `${ ... }` is **a normal block `{ ... }`**. Because the last expression of a block does not require a trailing `;` and evaluates to the block’s result, both simple expressions and multi-statement blocks work identically:

```hashed
const msg = "Hello, ${name}! Sum = ${const a = 1; a + 2}";
```

The resulting block value is converted to `string` via implicit cast / formatting protocol.

---

## 4. Type System, Inheritance, and Capabilities

### 4.1 Arbitrary-Width Integers and IEEE Floats

Hashed provides full numeric type parity across **compile-time VM**, **CPU runtime**, and **GPU (SPIR-V) shaders**:

| Family | Syntax | Examples | Semantics |
| --- | --- | --- | --- |
| Unsigned integers | `uN` ($N \in \mathbb{Z}, N > 0$) | `u1`, `u7`, `u8`, `u24`, `u64`, `u256` | $N$-bit unsigned integer |
| Signed integers | `iN` ($N \in \mathbb{Z}, N > 0$) | `i1`, `i7`, `i16`, `i24`, `i64`, `i128` | $N$-bit two's-complement signed integer |
| IEEE floats | `f16`, `f32`, `f64`, `f128` | `f16`, `f32`, `f64`, `f128` | Standard IEEE 754 binary floating-point |

#### Backend Lowering Guarantees
- **Non-power-of-2 and wide integers:** Supported everywhere. Widths $N \le 64$ are lowered using masking (unsigned) or sign-extension (signed) within native registers; widths $N > 64$ are lowered as multi-word limbs on both CPU and SPIR-V.
- **GPU `f128` (and `f64` fallback):** On GPUs without native `f128` (or `f64`) support, the SPIR-V backend lowers operations to compiler-synthesized software IEEE-754 arithmetic procedures operating on packed 32-bit word structs.

### 4.2 Type Inheritance

Types support **multiple inheritance**. Abstract supertypes define shared classification, capabilities, and required associated constants:

```text
          Int
         /   \
      UInt   SInt
       |       |
      uN      iN

      Float ─── f16, f32, f64, f128
```

Built-in capability and protocol supertypes include:

| Supertype | Meaning |
| --- | --- |
| `Int` / `UInt` / `SInt` | Integer, unsigned integer, signed integer families |
| `Float` | Floating-point family |
| `Stack` | Concrete size/layout known; values may be allocated on the stack |
| `Heap` | Values may be allocated on the heap |
| `Init` | Provides a custom initialization procedure for uninitialized declarations |
| `Cond` | Can be used directly as a truthiness condition in `if` and `check` |
| `Call`, `Assign`, `ImplicitCast`, `Add`, `Sub`, ... | Operator overloading protocols (see §5.2) |

### 4.3 No Implicit Fat Pointers (Static Specialization)

Hashed **never** creates implicit fat pointers or hidden runtime vtables.

- Abstract / non-memory supertypes (such as `Int`, `Float`, `Add`, or any supertype that does not inherit `Stack`) are allowed as parameter or binding types **only when they can be resolved statically on their own** (via compile-time specialization / monomorphization).
- **Allocation capability constraints:** A procedure may accept a parameter of a non-`Stack` supertype (e.g., `x: Int`) and allocate it on the stack inside its body. Doing so constrains callers to supply a concrete subtype of `Int` that **also inherits `Stack`** (e.g., `i32`). The identical rule applies to `Heap` allocations.

### 4.4 No Mutability Coloring in the Type System

`const` and `var` are **not** part of a value’s type. A `const` `i32` and a `var` `i32` have the exact same type `i32`, and references/wrappers are not duplicated into mutable vs. immutable variants.

Instead, `const` marks the underlying memory as **read-only**:
- **Direct mutations** to a `const` binding are rejected **statically** at compile time.
- **Indirect mutations** (through references, pointers, or indexing/field wrappers) install **traps** and **panic** at runtime (enforced via `.rodata` read-only memory pages for globals, read-only slot flags in the VM, and runtime guard traps for indirect native references).

---

## 5. Associated Constants, Uniform Access, and Operator Overloading

### 5.1 Associated Constants and Field/Method Desugaring

Every type may own **associated constants** (always immutable; types do not have associated mutable variables).

| Syntax | Meaning |
| --- | --- |
| `T::name` | Accesses associated constant `name` on type `T`. Like any value, it may be called with `()` or `[]`. |
| `v.:name` | Accesses associated constant `name` from the type of `v` (`typeof(v)::name`). |
| `v.name` | Assumes `v.:name` is a procedure taking 1 argument and invokes `(v.:name)(v)`. |
| `v.method(a, b)` | Invokes `(v.:method)(v, a, b)` (and `v.method[a, b]` invokes `(v.:method)[v, a, b]`). |

**Struct fields** are not a separate runtime mechanism: a struct type automatically provides associated 1-argument field accessor procedures, so `s.x` is simply `(s.:x)(s)`.

### 5.2 Operator Overloading via Supertypes

**Every operator in Hashed is overloadable** — including calls, assignment, and implicit casts.

Overloading works by inheriting the corresponding operator supertype. Each operator supertype declares one or more abstract associated constants (procedures); concrete subtypes down the inheritance hierarchy must provide implementations for them.

Core operator supertypes include:

| Operator Category | Supertype(s) |
| --- | --- |
| Call & Indexing | `Call` |
| Assignment | `Assign` |
| Implicit Conversion | `ImplicitCast` |
| Arithmetic | `Add`, `Sub`, `Mul`, `Div`, `Rem`, `Neg`, `Pos` |
| Comparison | `Eq`, `Ne`, `Lt`, `Le`, `Gt`, `Ge` |
| Logical / Bitwise | `And`, `Or`, `Xor`, `Not` |

### 5.3 Indexing via `Call`, Wrappers, and `Assign`

Hashed does **not** have a separate `x[i]` indexing syntax that conflicts with propagating calls. Instead, indexable types (arrays, slices, strings, maps, tuples) inherit **`Call`**:

- `arr(i)` — panicking index (panics if out of bounds).
- `arr[i]` — propagating index (fails if out of bounds; usable in `if arr[i] { ... }`).

To support both reading and writing (`const v = arr(i);` and `arr(i) = 42;`), indexing (and struct field accessors) return a lightweight **element wrapper / reference type** that:
1. Implements **`ImplicitCast`** to the underlying element/field type `T` (for reading), and
2. Implements **`Assign`** from `T` (for writing).

### 5.4 Compound `ImplicitCast`

Implicit casts may compose across **finite acyclic chains** (`A -> B -> C`).

- Because all operators desugar to associated type procedure calls, implicit casts apply uniformly wherever a target type is expected (procedure arguments, assignments, return values, and `expr : Type`).
- **Ambiguity rule:** If two or more distinct acyclic cast chains exist from source type `A` to target type `C`, compilation fails with an ambiguity error; the programmer must disambiguate explicitly using `expr : IntermediateType`.

---

## 6. Declarations, Overloading, Initialization, and Mutability

### 6.1 Name + Type Identity and Overloading

Bindings (`const` and `var`) are uniquely identified by their **`(name, type)` pair**, not by name alone:

```hashed
const x: i32 = 10;
const x: f64 = 3.14;

const a: i32 = x;          // resolves to x: i32
const b = x : f64;         // explicit disambiguation with `expr : Type`
```

- Multiple variables or constants with the same name are permitted in the same scope as long as their types differ.
- Procedure overloading and return-type polymorphism follow directly from this rule because procedures are constants with procedure types.
- Ambiguous references require explicit disambiguation via `expr : Type`.

### 6.2 Default Initialization and `Init`

Variables and constants may be declared without an explicit `= value` initializer:

```hashed
var counter: u64;
const default_cfg: Config;
```

- By default, uninitialized bindings have their memory **zeroed**.
- If the binding’s type inherits **`Init`**, the type’s custom initialization procedure runs instead to initialize the memory.

### 6.3 Redeclaration Semantics

Redeclaration follows the `(name, type)` identity rule:

- **Global scope:** Redeclaring the same `(name, type)` is a **compile-time error**.
- **Local scope:** Redeclaring an existing `(name, type)` **reuses the same memory slot**, invalidates the old value, and reinitializes the memory (via zeroing, `Init`, or the new initializer).
  - A local `const` may be redeclared as `var`, and a local `var` may be redeclared as `const`; the slot’s read-only protection updates accordingly.

### 6.4 Destructuring and Dropping (`_`)

```hashed
const q, r = divmod[17, 5];
const only_q, _ = divmod[17, 5];   // drops remainder
_ = side_effect();                 // drops return value
```

---

## 7. Expressions and Operators

### 7.1 Operator Precedence (Highest to Lowest)

| Precedence | Operators | Description |
| --- | --- | --- |
| 1 | `T::c`, `v.:c`, `v.f`, `expr(...)`, `expr[...]` | Associated constants, fields, methods, panicking/propagating calls & indexing (left-to-right) |
| 2 | `expr : Type` | Type disambiguation / cast (left-to-right) |
| 3 | `!`, `not`, `-`, `+`, `&` | Prefix / unary operators (right-to-left; `!` parses a full comptime expression) |
| 4 | `*`, `/`, `%` | Multiplicative (left-to-right) |
| 5 | `+`, `-` | Additive (left-to-right) |
| 6 | `==`, `!=`, `<`, `>`, `<=`, `>=` | Comparisons (left-to-right) |
| 7 | `and` | Logical / bitwise AND (left-to-right) |
| 8 | `or`, `xor` | Logical / bitwise OR and XOR (left-to-right) |
| 9 | `check`, `logic` | Failure-conversion prefix operators (bind looser than boolean/comparison ops, so `check x > 0 and y < 10` needs no parentheses) |
| 10 | `=`, `set`, `const`, `var`, `return`, `break`, `continue`, `escape`, `assert`, `fail`, `panic`, `proc`, `build` | Statement-level expressions |

### 7.2 Remainder Semantics (`%`)

On signed integers, `%` computes **truncated remainder** (the result has the same sign as the dividend, satisfying `(a / b) * b + (a % b) == a`). Division (`/`) or remainder (`%`) by zero triggers a **failure**.

### 7.3 Blocks

Blocks `{ e1; e2; e3 }` introduce a lexical scope and evaluate to the value of their final expression (or `()` if empty or terminated with `;`).

---

## 8. Control Flow and `Cond`

### 8.1 `Cond`-Aware `if` / `else`

`if` adapts cleanly to both boolean/truthy conditions and failure-based control flow using the **`Cond`** supertype:

1. **If the condition’s type inherits `Cond`** (such as `bool`):
   - `if` branches on the value’s `Cond` truthiness.
   - **Any failure occurring while evaluating the condition propagates past the `if`** (it is *not* silently swallowed as `false`).
2. **If the condition’s type does *not* inherit `Cond`**:
   - `if` uses **failure-based branching**: if the expression succeeds, the `then` branch runs; if it fails, the `else` branch runs (or `()` if no `else` is present).

```hashed
// Cond-based branching (no parentheses or `check` needed):
const label = if x > 0 {
    "positive"
} else if x == 0 {
    "zero"
} else {
    "negative"
};

// Failure inside a Cond expression propagates out:
if file.has_more[] {
    process();
};

// Failure-based branching (non-Cond expression):
const safe = if divmod[10, 0] { 1 } else { 99 };

// Explicitly catching failure on a Cond-returning proc via `logic`:
if logic file.has_more[] {
    // succeeded (regardless of whether it returned true or false)
};
```

### 8.2 Loops and Multi-Level Jumps

- `loop { ... }` repeats until exited via `break`, `escape`, `return`, or failure, evaluating to the value passed to `break` (default `()`).
- `break^`, `continue^`, `escape^` accept zero or more `^` modifiers to target enclosing loops or blocks.

---

## 9. Procedures and Calls

- Procedures are first-class values (`proc (a: i32, b: i32) -> i32 { ... }` or named `proc add(a: i32, b: i32) -> i32 { ... }`).
- Arguments may be positional, named (`b = 4`), or mixed.
- **Panicking call `f(args)`:** If `f` fails, the program panics.
- **Propagating call `f[args]`:** If `f` fails, failure propagates to the caller (or is caught by a non-`Cond` `if` or `logic`).

---

## 10. Failure Handling, `fail`, `check`, `logic`, `assert`, and `panic`

### 10.1 Valueless Failures

Failures in Hashed **carry no value** — a failure is a pure 1-bit control-flow signal. Any error codes, diagnostics, or structured error data must be communicated through explicit channels (out-parameters, return slots, context structs, logs, etc.).

### 10.2 Failure and Panic Constructs

| Construct | Behavior |
| --- | --- |
| `fail` | Expression that immediately raises a failure. Takes no payload. |
| `check expr` | Evaluates `expr` (must inherit `Cond`). If false, raises a failure; if true, succeeds. Low precedence allows `check a > 0 and b != 0` without parentheses. |
| `logic expr` | Evaluates `expr`, catches any failure, and returns `bool` (`true` on success, `false` on failure). |
| `assert cond` / `assert cond, msg` | Evaluates `cond` (`Cond`); if false, **immediately panics** (does *not* fail). |
| `panic` / `panic msg` | Immediately aborts execution with an error message on stderr. |

---

## 11. Compile-Time VM, `build` Blocks, and Type API

### 11.1 Compile-Time Execution

- `! expr` compiles `expr` to Hashed bytecode, runs it on the compile-time VM, and embeds the resulting value/type into the surrounding program.
- Top-level `build { ... }` blocks execute on the compile-time VM during compilation.
- Lexical scope inheritance for `!` expressions follows block nesting (subsequent `!` expressions in the same block inherit earlier `!` bindings; inner blocks inherit from outer blocks without leaking out).

### 11.2 Compile-Time Type API

Compile-time code has access to a first-class **Type API** (via `std.type` / compiler intrinsics) for reflection and type generation, including:

- Querying type properties: `size_of(T)`, `align_of(T)`, `inherits(T, Super)`, `is_int(T)`, `int_bits(T)`, `is_signed(T)`, `is_float(T)`.
- Inspecting structure: enumerating associated constants, struct fields, procedure parameter/return types.
- Constructing new types at compile time: declaring structs, specifying inherited supertypes, attaching associated constants, and specializing generic types — replacing string-based type descriptors with real first-class types.

### 11.3 Programmatic Module Registration

In addition to automatic directory-based module loading, compile-time code can dynamically register modules from any path accessible to the compile-time VM:
- In **Path Mode**, anywhere on the host filesystem.
- In **Project Mode**, anywhere within `/` (`<git-root>`).

---

## 12. Modules, `nostdlib`, and C23 Interoperability

### 12.1 Directory and Programmatic Modules

- A directory module contains an optional `module.hd` entry file plus sibling `.hd`, `.c`, and subdirectory child modules.
- Additional modules may be attached at compile time via the VM module API (§11.3).

### 12.2 Automatic `std` Import and `nostdlib`

- `std` is **automatically available** in every module without needing to exist in the project’s directory tree.
- Including the `nostdlib` directive in a module disables automatic `std` import (for freestanding, kernel, or zero-dependency builds).

### 12.3 C23 Interoperability

- `.c` files inside modules are compiled by Hashed’s built-in C23 compiler and exposed as child modules.
- In **Project Mode**, only standard C23 headers are provisioned; in **Path Mode**, host headers are also accessible.

---

## 13. Binary Format, ELF Sections, `binfmt_misc`, and Backends

### 13.1 Custom ELF Sections (`.hashed.bc` & `.hashed.meta`)

Hashed embeds compile-time bytecode and type/module metadata directly inside standard ELF files using custom non-`SHF_ALLOC` sections:

- **`.hashed.bc`**: Hashed VM bytecode (compile-time procedures, generic/polymorphic templates, or runtime VM bytecode).
- **`.hashed.meta`**: Serialized type hierarchy, associated constant tables, and ABI signatures.

Because these sections omit `SHF_ALLOC` in native `.so` shared libraries and executables, the Linux dynamic loader (`ld.so`) never maps them into runtime RAM — **zero runtime memory overhead**, while the Hashed compiler can import any `.so` directly with no separate header files.

### 13.2 Architecture-Independent Bytecode Executables (`binfmt_misc`)

- Compiling to the **bytecode target** produces a single architecture-independent ELF executable containing `.hashed.bc` and `.hashed.meta`.
- Installing `hashed` on Linux registers a native kernel **`binfmt_misc`** rule (via `/usr/lib/binfmt.d/hashed.conf`).
- Running `./app` directly invokes the Hashed VM on the bytecode ELF — without tying bytecode binaries to any specific CPU architecture.
- Any bytecode ELF can later be lowered ahead of time to a native binary.

### 13.3 Compilation Targets

| Target | Output | Execution |
| --- | --- | --- |
| **Bytecode VM** | Architecture-independent ELF (`.hashed.bc`) | Direct `./app` via Linux `binfmt_misc`, or `hashed run` |
| **Native Linux x86_64** | Standalone ELF64 executable or `.so` | Direct native execution; dynamically links `libhashed_std.so` by default |
| **SPIR-V 1.3** | GPU shader binary (`.spv`) | Vulkan / GPU compute, vertex, and fragment stages |

---

## 14. Standard Library Packaging & Layout (`std`)

- **Shared library by default:** When `hashed` is installed on Linux, the standard library is installed as a shared library (`libhashed_std.so`) containing native runtime code in `.text` and compile-time bytecode/types/generics in non-`SHF_ALLOC` `.hashed.bc`/`.hashed.meta` sections.
- Compiled Hashed programs dynamically link `libhashed_std.so` by default to share physical memory across processes (following standard Linux shared-library practice).
- External third-party / desktop C-library bindings are **split out of `std` into `vendor`**.

---

## 15. Core `std` Modules

Core `std` provides self-contained Linux and language primitives with **no libc dependency**:

| Module | Responsibility |
| --- | --- |
| `std` | Root metadata, core supertypes (`Int`, `UInt`, `SInt`, `Float`, `Stack`, `Heap`, `Cond`, `Init`, operator protocols) |
| `std.type` | Compile-time type reflection and construction API |
| `std.io` | Stdin/stdout/stderr I/O over Linux syscalls |
| `std.fs` | Filesystem syscalls and path helpers |
| `std.str` | UTF-8 string utilities and formatting |
| `std.math` | Numeric math constants and generic `Int`/`Float` math |
| `std.vec` | Vectors and matrices (CPU & SPIR-V) |
| `std.collections` | Real compile-time-generic `List(T)`, `Map(K, V)`, `Set(T)`, `Option(T)`, `Pair(A, B)` |
| `std.mem` | Allocators, slices, raw memory helpers |
| `std.time` | Linux monotonic/wall clocks (`clock_gettime`) |
| `std.rand` | Linux CSPRNG (`getrandom`) |
| `std.thread` | **Pure-Linux threading** built directly on `clone3` + `futex` syscalls (no libc/pthread dependency) |
| `std.dynlib` | Runtime dynamic library loading |
| `std.build` | Compile-time build, linking, and module registration API |
| `std.compile` | Multi-backend compilation (bytecode, native x86_64, SPIR-V) |
| `std.gpu` | Shader compilation and compute dispatch helpers |
| `std.sys.linux_amd64` | Complete Linux x86_64 syscall table and wrappers |

---

## 16. Vendored Ecosystem Libraries (`vendor`)

External system and C-library bindings live outside `std` in `vendor`:

| Module | Underlying Library | Description |
| --- | --- | --- |
| `vendor.vulkan` | `libvulkan.so.1` | Full Vulkan 1.4 API bindings and loader helpers |
| `vendor.wayland` | `libwayland-client.so.0` | Wayland core protocol + stable `xdg-shell` bindings |
| `vendor.pulse` | `libpulse.so.0`, `libpulse-simple.so.0` | PulseAudio client bindings (simple + core API) |
| `vendor.pipewire` | `libpipewire-0.3.so` | Native PipeWire client bindings (low-latency audio, video, MIDI, SPA pods/streams) |
| `vendor.pthread` | `libc.so.6` | POSIX threads & mutexes for programs interoperating with glibc / C libraries |
