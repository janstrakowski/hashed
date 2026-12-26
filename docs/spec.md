# The Hashed Language Formal Specification

> **Document:** Formal Language, VM, Binary Format, and Standard Library Specification  
> **Version:** `1.0-draft` (Theoretical Next-Generation Architecture)  
> **Companion Documents:** `docs/reference.md` (commit `b14a06e` implementation snapshot), `docs/reference-next.md` (design summary)

---

## Table of Contents

1. [Conventions, Notation, and Conformance](#1-conventions-notation-and-conformance)
2. [Compilation Pipeline and Invocation Modes](#2-compilation-pipeline-and-invocation-modes)
3. [Lexical Specification](#3-lexical-specification)
4. [Syntactic Grammar](#4-syntactic-grammar)
5. [Type System, Subtyping, and Capabilities](#5-type-system-subtyping-and-capabilities)
6. [Associated Constants, Uniform Access, and Operator Protocols](#6-associated-constants-uniform-access-and-operator-protocols)
7. [Declarations, Overloading, Initialization, and Memory Model](#7-declarations-overloading-initialization-and-memory-model)
8. [Operational Semantics of Expressions, Control Flow, and Failures](#8-operational-semantics-of-expressions-control-flow-and-failures)
9. [Compile-Time Execution, Dynamic Modules, and C23 Interoperability](#9-compile-time-execution-dynamic-modules-and-c23-interoperability)
10. [Hashed Bytecode and Virtual Machine Specification](#10-hashed-bytecode-and-virtual-machine-specification)
11. [ELF Binary Formats, `binfmt_misc`, and Compilation Backends](#11-elf-binary-formats-binfmt_misc-and-compilation-backends)
12. [Command-Line Interface Specification](#12-command-line-interface-specification)
13. [Standard Library API Surface (`std`)](#13-standard-library-api-surface-std)
14. [Vendored Ecosystem API Surface (`vendor`)](#14-vendored-ecosystem-api-surface-vendor)

---

## 1. Conventions, Notation, and Conformance

### 1.1 Normative Language

The keywords **MUST**, **MUST NOT**, **SHALL**, **SHOULD**, and **MAY** in this specification are to be interpreted as normative requirements for any conforming Hashed compiler, virtual machine, and standard library implementation.

### 1.2 Formal Notation

- **Grammar:** Extended Backus–Naur Form (EBNF). Terminals appear in `'single quotes'`; non-terminals appear in `PascalCase`; `[ x ]` denotes optionality; `{ x }` denotes zero or more repetitions; `( a | b )` denotes alternation; `a - b` denotes set difference.
- **Type Judgments:**
  - $\Gamma \vdash e : \tau$ — Under environment $\Gamma$, expression $e$ has static type $\tau$.
  - $\tau_1 <: \tau_2$ — Type $\tau_1$ is a subtype of (inherits directly or transitively from) $\tau_2$.
  - $\tau_1 \leadsto \tau_2$ — Type $\tau_1$ defines a direct `ImplicitCast` to $\tau_2$.
  - $\tau_1 \leadsto^* \tau_2$ — Type $\tau_1$ converts to $\tau_2$ via a finite acyclic chain of `ImplicitCast` steps.
- **Operational Outcomes:** Evaluating an expression yields an outcome $\omega \in \{\text{Ok}(v),\; \text{Fail},\; \text{Return}(v),\; \text{Break}(k, v),\; \text{Continue}(k),\; \text{Escape}(k, v),\; \text{Panic}(m)\}$.

---

## 2. Compilation Pipeline and Invocation Modes

### 2.1 Compilation Phases

A conforming Hashed implementation SHALL process a program in the following ordered phases:

1. **Mode & Root Discovery:** Determine Path Mode or Project Mode, locate the root module, and configure the compile-time VM capability/sandbox policy.
2. **Lexical & Syntactic Analysis:** Tokenize UTF-8 source files and parse them into ASTs.
3. **Directive & Module Graph Construction:** Process `nostdlib`, `link`, and `include` directives; load directory modules, C23 `.c` child modules, and auto-imported `std` (unless `nostdlib` is present).
4. **Compile-Time Bytecode Compilation & Execution:**
   - Compile `build { ... }` blocks and `! expr` expressions to Hashed bytecode.
   - Execute `build { ... }` blocks in bottom-up dependency order (child modules before parents), allowing dynamic module registration and type generation.
   - Execute `! expr` expressions in lexical order, substituting resulting compile-time values and types.
5. **Type Checking, Overload Resolution & Static Specialization:**
   - Resolve `(name, type)` bindings, compound `ImplicitCast` chains, operator protocol desugarings, and static specialization of abstract supertypes.
   - Enforce `Stack` / `Heap` allocation capability constraints and static `const` direct-mutation checks.
6. **Target Lowering & Emission:** Lower the typed intermediate representation to one or more targets:
   - Architecture-independent Hashed Bytecode ELF (`.hashed.bc` + `.hashed.meta`),
   - Native Linux x86_64 ELF64 executable or shared library (`.so` with embedded non-`SHF_ALLOC` `.hashed.bc` + `.hashed.meta`),
   - SPIR-V 1.3 GPU shader binary (`.spv`).

### 2.2 Path Mode vs. Project Mode

| Property | Path Mode (`hashed <path>`) | Project Mode (`hashed`) |
| --- | --- | --- |
| Invocation | Explicit `<path>` argument | No `<path>` argument |
| Git Requirement | None | MUST be invoked inside a Git repository |
| Root Module | `<path>` (single `.hd` file or directory module) | `<git-root>/src` (directory module) |
| Comptime VM Root | Host filesystem `/` | `<git-root>` mapped to virtual `/` |
| Comptime VM IO | Unrestricted host access | Strictly confined to virtual `/` |
| Default Output Path | `./<module-name>` or `-o <out>` | `<git-root>/bin/<project-name>` |
| C23 Include Paths | C23 standard headers + host headers | **C23 standard headers only** |

#### 2.2.1 Project Mode Sandbox Rules

In Project Mode, the compile-time VM SHALL enforce:
1. **Virtual Root Mapping:** All paths passed to VM filesystem operations are resolved relative to `<git-root>` as `/`. Thus `/src/module.hd` maps to `<git-root>/src/module.hd`, and `/bin` maps to `<git-root>/bin`.
2. **Escape Prevention:** Symlinks and `..` segments MUST be canonicalized before access; any path resolving outside `<git-root>` MUST fail.
3. **No Ambient Host Capabilities:** Subprocess spawning, host environment variable leakage, raw network sockets, and arbitrary host filesystem access MUST be denied in Project Mode.
4. **Hermetic C23 Provisioning:** The built-in C23 compiler SHALL expose only the ISO/IEC 9899:2024 (C23) standard library headers (`<stddef.h>`, `<stdint.h>`, `<stdbool.h>`, `<limits.h>`, `<float.h>`, `<stdarg.h>`, `<stdbit.h>`, `<stdckdint.h>`, `<string.h>`, `<stdlib.h>`, `<stdio.h>`, `<math.h>`, etc.) and project-local headers inside `/`.

---

## 3. Lexical Specification

### 3.1 Encoding and Whitespace

- Source files MUST be valid UTF-8.
- **Whitespace** consists of one or more Unicode code points having the Unicode `White_Space` binary property (U+0009–U+000D, U+0020, U+0085, U+00A0, U+1680, U+2000–U+200A, U+2028, U+2029, U+202F, U+205F, U+3000).

### 3.2 Comments

```ebnf
Comment      = LineComment | BlockComment ;
LineComment  = '//' { AnyChar - LineBreak } ;
BlockComment = '/*' { BlockComment | ( AnyChar - '/*' - '*/' ) } '*/' ;
```

- Block comments **MUST nest**. An unterminated block comment is a lexical error.
- Comments act as token separators equivalent to whitespace.

### 3.3 Identifiers and the Drop Placeholder `_`

```ebnf
Ident      = RawIdent - '_' ;
RawIdent   = ( XID_Start | '_' ) { XID_Continue } ;
DropToken  = '_' ;   (* standalone single underscore not followed by XID_Continue *)
```

- Standalone `_` is **NOT** a valid `Ident`; it lexes as `DropToken` and may appear only in binding/assignment sink positions.
- Identifiers containing underscores (e.g., `_tmp`, `__meta`, `a_b`) are valid `Ident`s.

### 3.4 Contextual Keywords

Hashed has **no globally reserved keywords**. Every keyword token is lexically an identifier that takes syntactic precedence in grammatical positions where that keyword is valid:

| Category | Contextual Keywords |
| --- | --- |
| Declarations & Binding | `const`, `var`, `set`, `proc` |
| Control Flow | `if`, `else`, `loop`, `return`, `break`, `continue`, `escape` |
| Failure & Diagnostics | `fail`, `check`, `logic`, `assert`, `panic` |
| Metaprogramming & Modules | `build`, `link`, `include`, `nostdlib` |
| Logical / Bitwise Operators | `and`, `or`, `xor`, `not` |
| Boolean Literals | `true`, `false` |

**Disambiguation Rule:** When the parser is in a grammatical state where a contextual keyword $K$ is a valid next terminal, token $K$ SHALL be parsed as that keyword. In any grammatical state where $K$ is not a valid keyword (including immediately after `.`, `::`, `.:`, as a named argument key before `=`, or as a struct literal field name), $K$ SHALL be parsed as an `Ident`.

### 3.5 Numeric Literals

```ebnf
IntLiteral   = DecInt | BinInt | OctInt | HexInt ;
DecInt       = DecDigit { DecDigit } ;
BinInt       = '0b' { '0' | '1' } ;
OctInt       = '0o' { '0'..'7' } ;
HexInt       = '0x' { '0'..'9' | 'A'..'F' } ;

FloatLiteral = DecFloat | HexFloat ;
DecFloat     = DecInt '.' DecInt [ 'e' [ '+' | '-' ] { DecDigit } ] ;
HexFloat     = '0x' HexDigits '.' HexDigits 'p' [ '+' | '-' ] { HexDigit } ;
```

- Hexadecimal digits `A`–`F` MUST be uppercase.
- An empty digit sequence after `0b`, `0o`, or `0x` evaluates to `0`.
- An empty exponent after `e` or `p` defaults to `1`.
- Integer literals have compile-time type `IntLit <: Int`; float literals have compile-time type `FloatLit <: Float`.

### 3.6 String Literals and Interpolation

```ebnf
StringLit    = '"' { StringChar | EscapeSeq | InterpBlock } '"' ;
InterpBlock  = '${' BlockBody '}' ;
EscapeSeq    = '\' ( 'a' | 'b' | 'e' | 'f' | 'n' | 'r' | 't' | 'v' | '\' | '"' | '0' | '$' | '{' { HexDigit } '}' ) ;
```

- `InterpBlock` parses identically to a `{ BlockBody }` block expression.
- Its resulting value is implicitly converted to `string` via `ImplicitCast` or `Format::format` and concatenated into the enclosing string.

### 3.7 Operators and Punctuation

- **Operators:** `::`, `.:`, `.`, `->`, `==`, `!=`, `<=`, `>=`, `<`, `>`, `+`, `-`, `*`, `/`, `%`, `=`, `!`, `&`, `^`
- **Delimiters:** `(`, `)`, `[`, `]`, `{`, `}`, `,`, `;`, `:`

---

## 4. Syntactic Grammar

```ebnf
Module       = { Directive | TopItem } ;
Directive    = 'nostdlib' [ ';' ]
             | 'link' ( StringLit | Ident ) [ ';' ]
             | 'include' ( StringLit | Ident ) [ ';' ] ;

TopItem      = BuildBlock | Stmt ;
BuildBlock   = 'build' Block ;

Block        = '{' BlockBody '}' ;
BlockBody    = [ Stmt { ';' Stmt } [ ';' ] ] ;

Stmt         = Decl | AssignStmt | Expr ;

Decl         = ( 'const' | 'var' ) BindTarget { ',' BindTarget } [ '=' Expr ]
             | 'proc' Ident [ ProcParams ] [ '->' ReturnSpec ] Block ;

BindTarget   = ( Ident | DropToken ) [ ':' TypeExpr ] ;

AssignStmt   = [ 'set' ] AssignTarget { ',' AssignTarget } '=' Expr ;
AssignTarget = DropToken | PostfixExpr ;

Expr         = FlowExpr | CheckExpr ;

FlowExpr     = 'return' [ Expr { ',' Expr } ]
             | 'break' { '^' } [ Expr ]
             | 'continue' { '^' }
             | 'escape' { '^' } [ Expr ]
             | 'fail'
             | 'assert' Expr [ ',' Expr ]
             | 'panic' [ Expr ] ;

CheckExpr    = ( 'check' | 'logic' ) CheckExpr | OrExpr ;
OrExpr       = AndExpr { ( 'or' | 'xor' ) AndExpr } ;
AndExpr      = CmpExpr { 'and' CmpExpr } ;
CmpExpr      = AddExpr { ( '==' | '!=' | '<' | '>' | '<=' | '>=' ) AddExpr } ;
AddExpr      = MulExpr { ( '+' | '-' ) MulExpr } ;
MulExpr      = UnaryExpr { ( '*' | '/' | '%' ) UnaryExpr } ;
UnaryExpr    = ( '!' | 'not' | '-' | '+' | '&' ) UnaryExpr | CastExpr ;
CastExpr     = PostfixExpr { ':' TypeExpr } ;

PostfixExpr  = PrimaryExpr { PostfixOp } ;
PostfixOp    = '::' Ident
             | '.:' Ident
             | '.' Ident [ CallSuffix ]
             | CallSuffix ;

CallSuffix   = '(' [ ArgList ] ')' | '[' [ ArgList ] ']' ;
ArgList      = Arg { ',' Arg } [ ',' ] ;
Arg          = [ Ident '=' ] Expr ;

PrimaryExpr  = IntLiteral | FloatLiteral | StringLit | 'true' | 'false'
             | Ident
             | Block
             | IfExpr
             | LoopExpr
             | ProcExpr
             | ParenExpr ;

IfExpr       = 'if' Expr Block [ 'else' ( IfExpr | Block ) ] ;
LoopExpr     = 'loop' Block ;
ProcExpr     = 'proc' [ ProcParams ] [ '->' ReturnSpec ] Block ;
ProcParams   = '(' [ Param { ',' Param } [ ',' ] ] ')' ;
Param        = Ident ':' TypeExpr [ '=' Expr ] ;
ReturnSpec   = ReturnItem { ',' ReturnItem } ;
ReturnItem   = [ Ident ':' ] TypeExpr ;

ParenExpr    = '(' ')'
             | '(' StructField { ',' StructField } [ ',' ] ')'
             | '(' Expr ',' [ Expr { ',' Expr } [ ',' ] ] ')'
             | '(' Expr ')' ;
StructField  = Ident '=' Expr ;

TypeExpr     = ProcType | PostfixType ;
ProcType     = TypeList '->' ReturnSpec ;
TypeList     = PostfixType { ',' PostfixType } ;
PostfixType  = PrimaryType { '::' Ident | '(' [ ArgList ] ')' | '[' [ Expr | '&' ] ']' } ;
PrimaryType  = '&' TypeExpr | '!' Expr | '(' TypeExpr ')' | Ident ;
```

### 4.1 Operator Precedence Table

| Level | Operators | Associativity |
| --- | --- | --- |
| 1 (Highest) | `T::c`, `v.:c`, `v.f`, `e(...)`, `e[...]` | Left-to-right |
| 2 | `e : Type` | Left-to-right |
| 3 | `!`, `not`, `-`, `+`, `&` | Right-to-left |
| 4 | `*`, `/`, `%` | Left-to-right |
| 5 | `+`, `-` | Left-to-right |
| 6 | `==`, `!=`, `<`, `>`, `<=`, `>=` | Left-to-right |
| 7 | `and` | Left-to-right |
| 8 | `or`, `xor` | Left-to-right |
| 9 | `check`, `logic` | Right-to-left |
| 10 (Lowest) | `=`, `set`, `const`, `var`, `return`, `break`, `continue`, `escape`, `assert`, `fail`, `panic`, `proc`, `build` | Statement-level |

---

## 5. Type System, Subtyping, and Capabilities

### 5.1 Built-in Concrete Types

| Type | Description | Built-in Supertypes |
| --- | --- | --- |
| `unit` (`()`) | Zero-sized empty value | `Stack`, `Heap`, `Eq`, `Ne` |
| `bool` | Boolean (`true`, `false`), 1-byte layout | `Stack`, `Heap`, `Cond`, `Eq`, `Ne`, `And`, `Or`, `Xor`, `Not`, `Format` |
| `uN` ($N \ge 1$) | $N$-bit unsigned integer | `UInt`, `Int`, `Stack`, `Heap`, arithmetic/bitwise/cmp protocols, `Format` |
| `iN` ($N \ge 1$) | $N$-bit two's-complement signed integer | `SInt`, `Int`, `Stack`, `Heap`, arithmetic/bitwise/cmp protocols, `Format` |
| `f16`, `f32`, `f64`, `f128` | IEEE 754 binary floats | `Float`, `Stack`, `Heap`, arithmetic/cmp protocols, `Format` |
| `IntLit`, `FloatLit` | Unsized compile-time literal types | `Int` / `Float`, `ImplicitCast` to fitting concrete numeric types |
| `string` | Immutable UTF-8 byte view `(ptr, len)` | `Stack`, `Heap`, `Call`, `Eq`, `Ne`, `Add`, `Format` |
| `ptr` | Untyped raw address | `Stack`, `Heap`, `Eq`, `Ne` |
| `type` | Compile-time first-class type value | `Eq`, `Ne` |
| `&T` | Reference to a value of type `T` | `Stack`, `Heap`, `ImplicitCast` (to `T`), `Assign` (from `T`) |
| `T[N]` | Fixed-size array of $N$ elements | `Stack` (if `T <: Stack`), `Heap`, `Call` |
| `T[]` | Dynamically-sized slice `(ptr, len)` | `Stack`, `Heap`, `Call` |
| `(T1, T2, ...)` | Tuple type | `Stack` (if all `Ti <: Stack`), `Heap`, `Call` |
| `struct` | Named-field product type | `Stack` (if all fields `<: Stack`), `Heap`, synthesized field procs |
| `A -> R` | Procedure type | `Stack`, `Heap`, `Call` |

### 5.2 Numeric Width Lowering Rules

All `uN`, `iN` ($N \ge 1$), and `f16`/`f32`/`f64`/`f128` types MUST be supported across the **VM**, **native x86_64**, and **SPIR-V 1.3**:

1. **Integers $1 \le N \le 64$:**
   - Stored in the smallest power-of-2 byte width $\ge \lceil N/8 \rceil$ in standalone memory (or packed inside bit-packed structs).
   - Arithmetic on `uN` masks results with $(1 \ll N) - 1$; arithmetic on `iN` sign-extends bit $N-1$ across upper register bits.
2. **Integers $N > 64$:**
   - Lowered to fixed arrays of $\lceil N/64 \rceil$ `u64` limbs on x86_64/VM, or $\lceil N/32 \rceil$ `u32` limbs on SPIR-V, with compiler-synthesized carry/borrow/shift/division routines.
3. **Floating-point on SPIR-V:**
   - `f32` maps directly to SPIR-V `OpTypeFloat 32`.
   - `f16` and `f64` use native SPIR-V capabilities (`Float16`, `Float64`) when enabled, or fall back to software IEEE-754 routines.
   - `f128` lowers to a 128-bit struct (`struct { w0: u32, w1: u32, w2: u32, w3: u32 }`) with compiler-emitted IEEE-754 binary128 software arithmetic procedures (`add`, `sub`, `mul`, `div`, `neg`, `cmp`, `cvt`).

### 5.3 Multiple Type Inheritance ($\tau_1 <: \tau_2$)

- Inheritance forms a **directed acyclic graph (DAG)**: cycles in the inheritance relation are compile-time errors.
- Subtyping is reflexive ($\tau <: \tau$) and transitive ($\tau_1 <: \tau_2 \land \tau_2 <: \tau_3 \implies \tau_1 <: \tau_3$).
- **Abstract Supertypes:** A supertype may declare abstract associated constants (signature without body). Any concrete (instantiable) subtype MUST provide a binding for every inherited abstract associated constant.
- **Diamond Disambiguation:** If a type inherits two distinct concrete associated constants of the same `(name, type)` from two supertypes, referencing it unqualified is a compile-time ambiguity error unless overridden on the subtype or qualified via `SuperType::name`.

### 5.4 Allocation Capabilities (`Stack`, `Heap`) and Static Specialization

Hashed **MUST NOT** synthesize implicit fat pointers or runtime vtables.

- Abstract supertypes (such as `Int`, `Float`, `Add`, `Cond`, or any type not inheriting `Stack`) may appear in procedure parameter lists and generic definitions **only where they resolve statically via compile-time specialization (monomorphization)**.
- **Allocation Rule:** If a procedure body allocates a value of parameter type $P$ (where $P$ does not inherit `Stack`) on the stack, every call site passing an argument of concrete type $T <: P$ MUST satisfy $T <: \text{Stack}$; otherwise compilation fails. The identical rule governs heap allocations with $T <: \text{Heap}$.

### 5.5 Compound `ImplicitCast` ($\tau_1 \leadsto^* \tau_2$)

A value of type $A$ may implicitly convert to expected type $C$ if there exists a **unique shortest or unique acyclic chain** $A = T_0 \leadsto T_1 \leadsto \dots \leadsto T_k = C$ ($k \ge 1$) where each $T_i$ implements `ImplicitCast` targeting $T_{i+1}$ and all $T_i$ are pairwise distinct:

- **Cycle Prohibition:** Cast search MUST NOT revisit any type already on the current chain.
- **Ambiguity Error:** If two or more distinct acyclic chains exist from $A$ to $C$, the compiler SHALL emit a compile-time ambiguity error; the caller MUST disambiguate explicitly via `expr : T_j`.
- **Uniform Application:** Because every operator desugars to an associated procedure call, `ImplicitCast` applies uniformly at call arguments, assignment RHS, `return` values, `if`/`check` conditions, string interpolation, and `expr : Type`.

---

## 6. Associated Constants, Uniform Access, and Operator Protocols

### 6.1 Associated Constants

- Types may bind **associated constants** only (no mutable associated variables).
- Associated constants obey `(name, type)` overloading just like module/local constants.

### 6.2 Uniform Access Desugaring

| Surface Syntax | Desugared Form | Notes |
| --- | --- | --- |
| `T::c` | Lookup associated constant `c` on type `T` | First-class value; callable if `c` is a proc or inherits `Call` |
| `v.:c` | `typeof(v)::c` | Static lookup on `v`'s compile-time type |
| `v.f` | `(v.:f)(v)` | Assumes `v.:f` is a 1-arg proc; struct fields use this rule |
| `v.m(a1, ...)` | `(v.:m)(v, a1, ...)` | Panicking method call |
| `v.m[a1, ...]` | `(v.:m)[v, a1, ...]` | Propagating method call |

### 6.3 Built-in Operator Protocols

All operators desugar to calls on associated constants declared by the corresponding protocol supertype:

| Protocol Supertype | Required Associated Constant | Surface Syntax |
| --- | --- | --- |
| `Call` | `call` | `x(args)` (panicking), `x[args]` (propagating) |
| `Assign` | `assign` | `lhs = rhs`, `set lhs = rhs` |
| `ImplicitCast` | `cast` | Implicit conversions & `expr : T` |
| `Init` | `init` | Uninitialized `var`/`const` declarations |
| `Cond` | `cond` (`Self -> bool`) | `if expr`, `check expr`, `assert expr` |
| `Format` | `format` (`Self -> string`) | String interpolation `${expr}` |
| `Add`, `Sub`, `Mul`, `Div`, `Rem` | `add`, `sub`, `mul`, `div`, `rem` | `+`, `-`, `*`, `/`, `%` |
| `Neg`, `Pos` | `neg`, `pos` | Unary `-`, `+` |
| `Eq`, `Ne`, `Lt`, `Le`, `Gt`, `Ge` | `eq`, `ne`, `lt`, `le`, `gt`, `ge` | `==`, `!=`, `<`, `<=`, `>`, `>=` |
| `And`, `Or`, `Xor`, `Not` | `and`, `or`, `xor`, `not` | `and`, `or`, `xor`, `not` |

### 6.4 Indexing and Field Access Wrapper Protocol

Indexable types (`T[]`, `T[N]`, `string`, `List(T)`, `Map(K, V)`, tuples) inherit **`Call`**:
- `c(k)` invokes `Call::call` as a panicking call; `c[k]` invokes `Call::call` as a propagating call.
- For mutable containers and structs, `Call::call` (and synthesized struct field getters `S::field`) return a **wrapper/reference type** `ElemRef(T)` (or `&T`) that:
  1. Inherits `ImplicitCast` targeting `T` (so `const x: T = c(k);` reads the value), and
  2. Inherits `Assign` accepting `T` (so `c(k) = val;` and `s.field = val;` write through the wrapper).

---

## 7. Declarations, Overloading, Initialization, and Memory Model

### 7.1 `(name, type)` Environment

Every lexical scope maps `(Ident, Type) -> Slot`:
- Multiple `const` or `var` declarations with the same `Ident` MAY coexist in the same scope provided their types are distinct.
- When an `Ident` is referenced, the compiler selects the unique matching `(Ident, Type)` compatible with the expected context type (directly or via unambiguous `ImplicitCast`). If zero or more than one matches exist, compilation fails; `expr : Type` disambiguates explicitly.

### 7.2 Initialization and `Init`

When a `var` or `const` declaration omits `= expr`:
1. The allocated memory is zero-filled.
2. If `T <: Init`, `T::init(&slot)` is invoked immediately to initialize the value.

### 7.3 Redeclaration Rules

- **Global / Module Scope:** Declaring a binding whose `(Ident, Type)` already exists in the same module scope is a **compile-time error**.
- **Local Scope:** Declaring a binding whose `(Ident, Type)` already exists in the same local scope:
  1. **Reuses the existing memory slot**,
  2. **Invalidates** the prior value,
  3. **Reinitializes** the slot (zeroing + `Init` if no initializer, or writing the new initializer), and
  4. **Updates the slot's read-only state** — `const` MAY be redeclared as `var`, and `var` MAY be redeclared as `const`.
- Inner lexical blocks shadow outer scopes without mutating outer slots.

### 7.4 Read-Only `const` Memory Model (No Mutability Coloring)

`const` is a **memory protection property**, not a type qualifier:
1. **Static Catch (Direct Writes):** Any direct assignment to a `const` binding (`c = v;`) MUST be rejected at compile time.
2. **Runtime Trap (Indirect Writes):** Any indirect write to `const`-backed memory through a pointer, reference, or wrapper MUST trigger a runtime trap that **panics**:
   - **Global `const`:** Placed in read-only ELF `.rodata` pages (hardware MMU fault caught by the runtime panic handler).
   - **VM `const`:** Marked with a read-only flag on the VM memory slot; any store instruction to a read-only slot traps immediately into panic.
   - **Native Local / Heap `const`:** Protected via compiler-emitted write-guard traps on indirect reference/wrapper assignments.

### 7.5 Drop Semantics (`_`)

In `_ = expr;` or destructuring `const a, _ = expr;`, `expr` is fully evaluated (preserving side effects and failures), and the value bound to `_` is discarded.

---

## 8. Operational Semantics of Expressions, Control Flow, and Failures

### 8.1 Valueless Failures

The failure outcome `Fail` carries **no value and no payload**. Programs requiring error details MUST transmit them via explicit channels (out-parameters, return structs, thread-local state, or logging).

### 8.2 Evaluation Rules

1. **Immediate Failure (`fail`):** Always evaluates to `Fail`.
2. **Panicking Call `f(args)`:**
   - Evaluates `f` and `args` left-to-right (propagating any `Fail` during argument evaluation).
   - Invokes `f`: if the callee yields `Ok(v)` or `Return(v)`, yields `Ok(v)`; if the callee yields `Fail`, yields `Panic("unhandled failure")`.
3. **Propagating Call `f[args]`:**
   - Evaluates `f` and `args` left-to-right.
   - Invokes `f`: if the callee yields `Ok(v)` or `Return(v)`, yields `Ok(v)`; if the callee yields `Fail`, propagates `Fail`.
4. **Conditional Branching (`if c { t } else { e }`):**
   - **Case 1 (`typeof(c) <: Cond`):** Evaluate `c`.
     - If `c` yields `Fail`, propagate `Fail` **past the `if`**.
     - If `c` yields `Ok(v)` and `Cond::cond(v) == true`, evaluate `{ t }`.
     - Otherwise evaluate `{ e }` (or `Ok(())` if `else` is absent).
   - **Case 2 (`typeof(c) </: Cond`):** Evaluate `c`.
     - If `c` yields `Ok(_)`, evaluate `{ t }`.
     - If `c` yields `Fail`, **catch** `Fail` and evaluate `{ e }` (or `Ok(())` if `else` is absent).
5. **Check (`check c`):** Requires `typeof(c) <: Cond`. Evaluates `c`; if `Fail`, propagates `Fail`; if `Cond::cond(v) == true`, yields `Ok(())`; if `false`, yields `Fail`.
6. **Logic (`logic e`):** Evaluates `e`; if `Ok(_)`, yields `Ok(true)`; if `Fail`, catches it and yields `Ok(false)`.
7. **Assert (`assert c` / `assert c, msg`):** Requires `typeof(c) <: Cond`. Evaluates `c`; if `Cond::cond(v) == false`, immediately yields `Panic(msg)` (default `"assertion failed"`). Does **not** yield `Fail`.
8. **Panic (`panic` / `panic msg`):** Immediately aborts execution with `Panic(msg)` printed to stderr.
9. **Loops and Multi-Level Jumps:**
   - `loop { body }` repeats `{ body }`. `Break(0, v)` exits the loop with `Ok(v)`; `Break(k, v)` ($k > 0$) decrements to `Break(k - 1, v)` and propagates outward; `Continue(0)` restarts the loop; `Continue(k)` ($k > 0$) propagates `Continue(k - 1)` outward.
   - Block `{ ... }` catches `Escape(0, v)` yielding `Ok(v)` and propagates `Escape(k - 1, v)` for $k > 0$.
   - The number of `^` tokens equals $k$.
10. **Integer Division and Remainder:**
    - `/` and `%` on signed integers use truncation toward zero (`(a / b) * b + (a % b) == a`).
    - Division or remainder by zero yields `Fail`.

---

## 9. Compile-Time Execution, Dynamic Modules, and C23 Interoperability

### 9.1 `!` Lexical Scope Rules

- Within a block `{ ... }`, comptime bindings created by `!` expressions are visible to all subsequent `!` expressions in the same block and in nested blocks.
- Comptime bindings created inside a nested block do **not** escape to enclosing blocks.

### 9.2 `build` Blocks

- Top-level `build { ... }` blocks run on the compile-time VM before runtime lowering.
- Child module `build` blocks execute before their parent module's `build` blocks.
- `build` blocks may call `std.build` and `std.mod` APIs to register libraries, add modules, inspect targets, or generate source/types.

### 9.3 Module Resolution & `nostdlib`

1. Every module automatically imports `std` into its root namespace unless the `nostdlib` directive appears in that module.
2. Directory modules automatically bind sibling `*.hd`, `*.c`, and non-dot subdirectories alphabetically as child modules.
3. Compile-time code may dynamically attach additional modules from any path permitted by the VM sandbox via `std.mod.add(name, path)`.

### 9.4 C23 Interoperability

- Any `.c` file inside a module is compiled by Hashed's integrated C23 compiler and exposed as a child module whose exported C functions, structs, and constants are directly callable from Hashed.
- Header search paths follow §2.2 (C23 standard headers only in Project Mode).

---

## 10. Hashed Bytecode and Virtual Machine Specification

### 10.1 VM Architecture

The Hashed VM is a **deterministic, typed register-based virtual machine** used identically for compile-time evaluation and standalone bytecode execution:

- **Execution Frame:** Virtual register file (`r0..rN`), stack memory arena, read-only tag bitmap (for `const` trap enforcement), and a dedicated 1-bit **failure flag (`FF`)**.
- **Value Representation:** Unboxed primitives (`bool`, `uN`/`iN` up to 64-bit, `f16`/`f32`/`f64`), boxed wide primitives (`uN`/`iN` $> 64$, `f128`), references `(addr, flags)` where `flags` carries `READ_ONLY`, and compile-time `type` handles.
- **Capability Table:** Holds active IO/FS/process capabilities (full host table in Path Mode / runtime; virtual `/` chroot table in Project Mode).

### 10.2 Bytecode Instruction Set Overview

| Opcode Group | Instructions | Semantics |
| --- | --- | --- |
| Constants & Moves | `LOAD_CONST`, `LOAD_ZERO`, `MOV`, `CAST_IMPLICIT` | Load constant pool entry, zero slot, copy, invoke cast |
| Integer Arithmetic | `IADD`, `ISUB`, `IMUL`, `IDIV`, `IREM`, `INEG`, `IMASK`, `ISEXT` | Arbitrary-width `uN`/`iN` ops; `IDIV`/`IREM` by 0 sets `FF=1` |
| Float Arithmetic | `FADD`, `FSUB`, `FMUL`, `FDIV`, `FNEG`, `FCVT` | IEEE `f16`/`f32`/`f64`/`f128` ops |
| Bitwise & Compare | `BAND`, `BOR`, `BXOR`, `BNOT`, `SHL`, `SHR`, `CMP_EQ`, `CMP_LT`, ... | Bitwise and ordering comparisons |
| Memory & Protection | `ALLOC_STACK`, `ALLOC_HEAP`, `LOAD`, `STORE`, `SET_RO`, `SET_RW`, `REF` | `STORE` to `READ_ONLY` address traps → `Panic` |
| Calls & Dispatch | `CALL_PANIC`, `CALL_PROP`, `ASSOC_LOAD`, `RET` | `CALL_PANIC` panics if callee sets `FF=1`; `CALL_PROP` propagates `FF` |
| Control & Failure | `JMP`, `JMP_IF`, `JMP_FAIL`, `SET_FAIL`, `CLEAR_FAIL`, `PANIC` | Branching, `Cond` dispatch, `fail`, `logic`, `assert` |
| Metaprogramming | `TYPE_OP`, `MOD_ADD`, `HOST_CALL` | Comptime Type API, dynamic module registration, sandboxed IO / syscalls |

---

## 11. ELF Binary Formats, `binfmt_misc`, and Compilation Backends

### 11.1 Custom ELF Sections

Hashed defines two standard ELF sections used across bytecode executables, native executables, and native `.so` shared libraries:

#### `.hashed.bc` (Bytecode Section)
- **Flags:** `0` (non-`SHF_ALLOC`) in native `.so`/executables so `ld.so` never maps it into runtime RAM; `0` in bytecode ELFs (read by the Hashed VM).
- **Binary Header:**
  ```text
  magic[8]       = "HASHEDBC"
  spec_major     : u16
  spec_minor     : u16
  flags          : u32
  entry_proc_id  : u32        // 0xFFFFFFFF for libraries
  const_pool_off : u64
  code_off       : u64
  code_len       : u64
  ```

#### `.hashed.meta` (Type & Module Metadata Section)
- **Flags:** `0` (non-`SHF_ALLOC`).
- **Contents:** Module export table, complete type inheritance DAG, associated constant tables, operator protocol bindings, generic/abstract procedure bytecode IDs, and native `.dynsym` ABI symbol mappings.

### 11.2 Architecture-Independent Bytecode Executables (`binfmt_misc`)

- Compiling to the bytecode target emits an **architecture-independent ELF file** (`e_type = ET_EXEC`, `e_machine = EM_NONE`, ELF OSABI/note identifying Hashed Bytecode) containing `.hashed.bc` and `.hashed.meta`.
- Installing `hashed` on Linux installs `/usr/lib/binfmt.d/hashed.conf` registering the Hashed bytecode ELF magic with the Linux kernel's native `binfmt_misc` subsystem, pointing to `/usr/bin/hashed`.
- Executing `./app` directly invokes `hashed` via the kernel to run `.hashed.bc` on the Hashed VM.
- Bytecode ELFs are **not** tied to any host CPU architecture and may be lowered ahead of time to native binaries via `hashed native`.

### 11.3 Native Linux x86_64 ELF64 Backend

- Emits standalone ELF64 executables and shared libraries (`.so`) directly without external assemblers or linkers.
- Dynamically links `libhashed_std.so` by default (unless `nostdlib` or `--static` is specified).
- Global `const` values reside in read-only `.rodata` segments (`PF_R`).
- Follows System V AMD64 ABI for C/shared-library interop.

### 11.4 SPIR-V 1.3 Shader Backend

- Compiles shader procedures to SPIR-V 1.3 (`OpCapability Shader`, `GLSL.std.450`) for `vertex`, `fragment`, and `compute` stages.
- Supports all Hashed integer widths (`uN`, `iN`) and IEEE float widths (`f16`, `f32`, `f64`, `f128`) via native instructions or compiler-emitted software routines (§5.2).

---

## 12. Command-Line Interface Specification

```text
hashed                                    Project Mode: compile /src in current Git repo to /bin
hashed <path> [-o <out>]                  Path Mode: compile <path> to native binary (default)
hashed bytecode [<path>] [-o <out>]       Compile to architecture-independent bytecode ELF (binfmt_misc)
hashed native <bytecode.elf> [-o <out>]   Lower a bytecode ELF ahead-of-time to native x86_64 ELF64
hashed run [<path>] [-- <args>...]        Compile to bytecode and run immediately on the Hashed VM
hashed build [<path>]                     Run build { ... } blocks and compile
hashed spirv <path> [-o <out.spv>] --stage vertex|fragment|compute [--entry <proc>]
hashed c <file.c>                         Invoke built-in C23 compiler
hashed inspect <file.elf|.so>             Inspect .hashed.meta and .hashed.bc sections
```

---

## 13. Standard Library API Surface (`std`)

When `hashed` is installed, `std` is installed as **`libhashed_std.so`** (native `.text` + non-`SHF_ALLOC` `.hashed.bc` and `.hashed.meta`). It is automatically imported into every module unless `nostdlib` is declared. Core `std` has **zero libc dependency**.

### 13.1 `std` (Root Module)

```hashed
const VERSION: string;

// Core abstract supertypes
const Int: type;
const UInt: type;          // inherits Int
const SInt: type;          // inherits Int
const Float: type;
const Stack: type;
const Heap: type;
const Init: type;          // requires ::init(self: &Self)
const Cond: type;          // requires ::cond(self: Self) -> bool
const Format: type;        // requires ::format(self: Self) -> string

// Operator protocol supertypes
const Call: type;          // requires ::call
const Assign: type;        // requires ::assign
const ImplicitCast: type;  // requires ::cast
const Add: type;  const Sub: type;  const Mul: type;  const Div: type;  const Rem: type;
const Neg: type;  const Pos: type;
const Eq: type;   const Ne: type;   const Lt: type;   const Le: type;   const Gt: type;   const Ge: type;
const And: type;  const Or: type;   const Xor: type;  const Not: type;
```

### 13.2 `std.type` (Compile-Time Type API)

All procedures in `std.type` execute on the compile-time VM.

```hashed
// Reflection & queries
proc of(v: any) -> type;
proc name(T: type) -> string;
proc size_of(T: type) -> u64;
proc align_of(T: type) -> u64;
proc inherits(T: type, Super: type) -> bool;
proc is_abstract(T: type) -> bool;
proc is_int(T: type) -> bool;
proc is_uint(T: type) -> bool;
proc is_sint(T: type) -> bool;
proc is_float(T: type) -> bool;
proc bit_width(T: type) -> u64;          // fails if not Int or Float

// Introspection
proc supertypes(T: type) -> type[];
proc fields(T: type) -> FieldInfo[];     // FieldInfo = (name: string, field_type: type, offset: u64)
proc assoc_consts(T: type) -> AssocInfo[]; // AssocInfo = (name: string, val_type: type)
proc proc_params(T: type) -> ParamInfo[];
proc proc_returns(T: type) -> type[];
proc has_implicit_cast(From: type, To: type) -> bool;

// Type construction
proc make_uint(bits: u64) -> type;       // returns uN
proc make_sint(bits: u64) -> type;       // returns iN
proc make_struct(fields: FieldDesc[], supers: type[] = ()) -> type;
proc make_abstract(supers: type[] = ()) -> type;
proc attach_const(T: type, name: string, value: any);
proc specialize(GenericProc: any, type_args: type[]) -> any;
```

### 13.3 `std.mod` & `std.build` (Compile-Time Module & Build API)

```hashed
// std.mod
proc add(name: string, path: string);            // registers file or dir module accessible to VM
proc add_so(name: string, so_path: string);      // imports module from ELF .hashed.bc/.hashed.meta
proc exists(name: string) -> bool;

// std.build
proc log(msg: string);
proc link_shared(lib_name: string);
proc include_static(archive_path: string);
proc set_output(path: string);
proc target_arch() -> string;
proc target_os() -> string;
proc is_project_mode() -> bool;
```

### 13.4 `std.mem` (Memory, Slices, and Allocators)

```hashed
const Allocator: type; // abstract supertype: ::alloc(self, size: u64, align: u64) -> ptr, ::free(self, p: ptr, size: u64)

proc page_allocator() -> PageAllocator;          // Linux mmap/munmap allocator
proc arena_new(backing: Allocator) -> ArenaAllocator;

proc slice_from_raw(T: type, p: ptr, len: u64) -> T[];
proc copy(dst: ptr, src: ptr, len: u64);
proc zero(dst: ptr, len: u64);
proc equal(a: ptr, b: ptr, len: u64) -> bool;

proc read(T: type, p: ptr) -> T;                 // T <: Stack
proc write(T: type, p: ptr, val: T);             // T <: Stack
```

### 13.5 `std.io` (Standard I/O)

```hashed
const STDIN:  i32 = 0;
const STDOUT: i32 = 1;
const STDERR: i32 = 2;

const Reader: type; // abstract: ::read(self, buf: u8[]) -> u64
const Writer: type; // abstract: ::write(self, buf: u8[]) -> u64

proc print(text: string);
proc println(text: string);
proc eprint(text: string);
proc eprintln(text: string);
proc read_stdin(buf: u8[]) -> u64;               // fails on IO error
proc write_fd(fd: i32, buf: u8[]) -> u64;        // fails on IO error
proc read_fd(fd: i32, buf: u8[]) -> u64;         // fails on IO error
```

### 13.6 `std.fs` (Filesystem)

At compile time in Project Mode, all paths are confined to virtual `/`. At runtime, backed directly by Linux syscalls.

```hashed
const O_RDONLY: u32; const O_WRONLY: u32; const O_RDWR: u32;
const O_CREAT:  u32; const O_TRUNC:  u32; const O_APPEND: u32;

const File: type; // inherits Stack, Reader, Writer
// File::open(path: string, flags: u32, mode: u32 = 0o644) -> File (fails on error)
// File::close(self: File)
// File::read(self: File, buf: u8[]) -> u64
// File::write(self: File, buf: u8[]) -> u64

proc read_all(path: string, alloc: Allocator) -> u8[];
proc write_all(path: string, data: u8[]);
proc exists(path: string) -> bool;
proc mkdir(path: string, mode: u32 = 0o755);
proc remove(path: string);
proc rename(old_path: string, new_path: string);
proc list_dir(path: string, alloc: Allocator) -> string[];
```

### 13.7 `std.str` (UTF-8 Strings)

```hashed
proc byte_len(s: string) -> u64;
proc is_empty(s: string) -> bool;
proc slice(s: string, start: u64, end: u64) -> string;  // fails if out of bounds
proc concat(a: string, b: string, alloc: Allocator) -> string;
proc repeat(s: string, count: u64, alloc: Allocator) -> string;
proc starts_with(s: string, prefix: string) -> bool;
proc ends_with(s: string, suffix: string) -> bool;
proc find(haystack: string, needle: string) -> u64;     // fails if not found
```

### 13.8 `std.math` (Generic Numeric Math)

```hashed
const PI:  f64;
const E:   f64;
const TAU: f64;

proc abs(x: Int) -> typeof(x);
proc abs(x: Float) -> typeof(x);
proc min(a: Int, b: typeof(a)) -> typeof(a);
proc min(a: Float, b: typeof(a)) -> typeof(a);
proc max(a: Int, b: typeof(a)) -> typeof(a);
proc max(a: Float, b: typeof(a)) -> typeof(a);
proc clamp(x: Int, lo: typeof(x), hi: typeof(x)) -> typeof(x);
proc clamp(x: Float, lo: typeof(x), hi: typeof(x)) -> typeof(x);
proc pow(base: Int, exp: UInt) -> typeof(base);
proc pow(base: Float, exp: typeof(base)) -> typeof(base);
proc sqrt(x: Float) -> typeof(x);
proc sin(x: Float) -> typeof(x);
proc cos(x: Float) -> typeof(x);
proc tan(x: Float) -> typeof(x);
proc floor(x: Float) -> typeof(x);
proc ceil(x: Float) -> typeof(x);
proc gcd(a: Int, b: typeof(a)) -> typeof(a);
```

### 13.9 `std.vec` (Vectors & Matrices — CPU & SPIR-V)

```hashed
proc Vec(T: type, N: u64) -> type;               // inherits Stack, Call, Add, Sub, Mul, Eq
proc Mat(T: type, R: u64, C: u64) -> type;       // column-major matrix

proc dot(a: Vec(Float, N), b: Vec(Float, N)) -> Float;
proc cross(a: Vec(Float, 3), b: Vec(Float, 3)) -> Vec(Float, 3);
proc length(v: Vec(Float, N)) -> Float;
proc normalize(v: Vec(Float, N)) -> Vec(Float, N);
proc identity(T: type, N: u64) -> Mat(T, N, N);
```

### 13.10 `std.collections` (Generic Containers)

```hashed
proc List(T: type) -> type;      // inherits Stack, Heap, Init, Call (indexing -> ElemRef(T))
// List(T)::push(self: &List(T), val: T)
// List(T)::pop(self: &List(T)) -> T             (fails if empty)
// List(T)::len(self: List(T)) -> u64
// List(T)::clear(self: &List(T))
// List(T)::free(self: &List(T))

proc Map(K: type, V: type) -> type; // inherits Stack, Heap, Init, Call (key lookup -> ElemRef(V))
// Map(K, V)::insert(self: &Map(K, V), key: K, val: V)
// Map(K, V)::remove(self: &Map(K, V), key: K)   (fails if absent)
// Map(K, V)::contains(self: Map(K, V), key: K) -> bool
// Map(K, V)::len(self: Map(K, V)) -> u64

proc Set(T: type) -> type;
proc Option(T: type) -> type;    // inherits Stack, Heap, Init, Cond
proc Pair(A: type, B: type) -> type;
```

### 13.11 `std.thread` (Pure-Linux Threading: `clone3` + `futex`)

Implemented directly over Linux kernel syscalls with **zero `libc` / `pthread` dependency**:

```hashed
const Thread: type;   // inherits Stack
const Mutex: type;    // inherits Stack, Init (futex-backed)
const CondVar: type;  // inherits Stack, Init (futex-backed)

proc spawn(entry: ptr -> (), arg: ptr, stack_size: u64 = 2097152) -> Thread; // fails on clone3 error
proc join(t: Thread);
proc detach(t: Thread);
proc yield();
proc current_tid() -> u32;

// Mutex::lock(self: &Mutex)
// Mutex::try_lock(self: &Mutex) -> bool
// Mutex::unlock(self: &Mutex)

// CondVar::wait(self: &CondVar, mu: &Mutex)
// CondVar::signal(self: &CondVar)
// CondVar::broadcast(self: &CondVar)

proc Atomic(T: type) -> type;                    // T <: Int or ptr
// Atomic(T)::load(self: &Atomic(T)) -> T
// Atomic(T)::store(self: &Atomic(T), val: T)
// Atomic(T)::cas(self: &Atomic(T), expected: T, desired: T) -> bool
// Atomic(T)::fetch_add(self: &Atomic(T), delta: T) -> T

proc Channel(T: type) -> type;                   // thread-safe bounded/unbounded channel
// Channel(T)::send(self: &Channel(T), val: T)   (fails if closed)
// Channel(T)::recv(self: &Channel(T)) -> T      (fails if closed & empty)
// Channel(T)::close(self: &Channel(T))
```

### 13.12 `std.time`, `std.rand`, `std.dynlib`, `std.compile`, `std.gpu`, `std.sys.linux_amd64`

```hashed
// std.time
proc monotonic_ns() -> u64;
proc realtime_ns() -> u64;
proc sleep_ns(ns: u64);

// std.rand
proc fill_bytes(buf: u8[]);                      // Linux getrandom(2)
proc u64_rand() -> u64;
proc f64_rand() -> f64;                          // uniform [0.0, 1.0)

// std.dynlib
const Library: type;
proc open(path: string) -> Library;              // fails if not found
proc sym(lib: Library, name: string) -> ptr;     // fails if not found
proc close(lib: Library);
proc call_c(fn_ptr: ptr, args: ...) -> u64;

// std.compile & std.gpu
proc to_bytecode(target: any) -> u8[];
proc to_x64(target: any) -> u8[];
proc to_spirv(kernel: any, stage: string) -> u32[];
proc dispatch_compute(shader: u32[], input: any) -> any;

// std.sys.linux_amd64
// All 386 Linux x86_64 SYS_<name> constants and sys_<name>(a1..a6) wrappers
proc syscall(num: u64, a1: u64 = 0, a2: u64 = 0, a3: u64 = 0, a4: u64 = 0, a5: u64 = 0, a6: u64 = 0) -> i64;
```

---

## 14. Vendored Ecosystem API Surface (`vendor`)

External C and desktop libraries are separated from `std` into `vendor` modules. Each vendor module links its corresponding system shared library dynamically.

### 14.1 `vendor.vulkan` (`libvulkan.so.1`)
- Complete Vulkan 1.4 constants, enums, bitmasks, struct layout descriptors, and exported symbols.
- `VK_MAKE_API_VERSION(variant: u32, major: u32, minor: u32, patch: u32) -> u32`
- `vk_load(name: string) -> ptr`, `vk_load_instance(inst: ptr, name: string) -> ptr`, `vk_load_device(dev: ptr, name: string) -> ptr`.

### 14.2 `vendor.wayland` (`libwayland-client.so.0`)
- Core Wayland client entry points, interface descriptors, `WL_SHM_FORMAT_*` constants, and stable `xdg-shell` protocol constants.
- Display/event helpers: `wl_connect`, `wl_disconnect`, `wl_roundtrip`, `wl_dispatch_pending`, `wl_flush`, `wl_get_fd`, `wl_prepare_read`, `wl_read_events`, `wl_cancel_read`, `wl_fixed_to_f64`, `wl_fixed_from_f64`, proxy & seat helpers.

### 14.3 `vendor.pulse` (`libpulse.so.0`, `libpulse-simple.so.0`)
- PulseAudio sample formats (`PA_SAMPLE_*`), stream flags, error codes, core mainloop/context/stream bindings, and Simple API wrappers (`pa_open_playback`, `pa_write`, `pa_drain`, `pa_close`).

### 14.4 `vendor.pipewire` (`libpipewire-0.3.so`)
- Native PipeWire multimedia graph bindings for low-latency audio, video (camera / screen capture), and MIDI:
  - Lifecycle: `pw_init`, `pw_deinit`, `pw_get_library_version`
  - Loops: `pw_main_loop_new`, `pw_main_loop_run`, `pw_main_loop_quit`, `pw_main_loop_destroy`, `pw_thread_loop_new`, `pw_thread_loop_start`, `pw_thread_loop_lock`, `pw_thread_loop_unlock`, `pw_thread_loop_stop`, `pw_thread_loop_destroy`
  - Core & Streams: `pw_context_new`, `pw_context_connect`, `pw_stream_new_simple`, `pw_stream_connect`, `pw_stream_dequeue_buffer`, `pw_stream_queue_buffer`, `pw_stream_set_active`, `pw_stream_destroy`
  - SPA Pods & Formats: `SPA_MEDIA_TYPE_*`, `SPA_MEDIA_SUBTYPE_*`, `SPA_AUDIO_FORMAT_*`, `SPA_VIDEO_FORMAT_*`, pod builder helpers.

### 14.5 `vendor.pthread` (`libc.so.6`)
- POSIX thread and mutex bindings (`thread_spawn`, `thread_join`, `thread_detach`, `mutex_new`, `mutex_lock`, `mutex_unlock`, `mutex_free`) provided specifically for programs interoperating with glibc-based C libraries that require a glibc Thread Control Block.
