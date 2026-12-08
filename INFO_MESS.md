# Information Mess For Specification Writing
- *Hashed* values are *everything is an expression* and smoothly integrated compile-time code metaprogramming.
- Everything is based on that everything is an expression that has a known type (even subexpressions; the entire AST). Before compilation the compiler has already got or deducted type of every expression.
- A type is a collection of *type attributes*, which are a triple of a string name, a reified type, and a value.
- The compiler and compile-time code access *type attribute* to get information about a type. For example operators invoke procedures stored as values of the type attributes specific to them: for example the call operator uses `(result) call{arg}`.
- The compiler takes an expression and produces artifacts in the build directory. The build directory is ./build by default or can be specified with -d --builddir (takes priority over an env-var) or HASHED_BUILDDIR.
- The compiler CLI is `cli [file]`. The file can be either file or directory. If there is no file the compiler runs in REPL. If file is directory, it treats it as a block expression, where each directory children that is either `.hshd` file or contains one in its underlying hierarchy is a const declaration with assigment of the directory child as an expression.
- Compile-time code can operate in the build directory but cannot operate outside it.
- ```
─"build"─<block>─
```
The *build* expression is a no-op of the type that has only `build` attribute of type `() ()` and the value is the *block*. The *block* attribute propagates to the parent expression, unless the parent expression has competing *build* attributes to be propagated. In that situation, the *build* attribute becomes all children *build* expressions (*build* expressions, not non-build expressions that just have *build* attribute) merged together into one block in the order of occurence. When the compiler starts, it seeks for the *build* attribute in the expression type: if it finds it, it runs the procedure, and quits, and if it does not, it runs as if the build procedure was `compile(main_expression)`
```
## Syntax
### Identifier
```
┬<XID_Start>┬<XID_Continue>┬
└───"_"─────┼──────────────┤
            └──────◄───────┘
```
where *XID_Start* is a Unicode codepoint with `XID_Start` *binary property*, and *XID_Continue* is a Unicode codepoint with `XID_Continue` *binary property*.

*Non-Special Char*:\
Any Unicode codepoint except the surrogate range (`U+D800`-`U+DFFF`), `"` (`U+0022`), `\` (`U+005C`), and `$` (`U+0024`).

### Integer
```
┬───┬<dec>┬────┬
│   └──◄──┘    │
└"0"┬"x"┬─────┬┤
    │   ├<hex>┤│
    │   └──◄──┘│
    ├"o"┬─────┬┤
    │   ├<oct>┤│
    │   └──◄──┘│
    └─"b"┬───┬─┘
         ├"0"┤
         ├"1"┤
         └─◄─┘
```
where *dec* is a Unicode codepoint in `0`-`9` (`U+0030`-`U+0039`) range, *hex* is a Unicode codepoint in `0`-`9` (`U+0030`-`U+0039`) or `A`-`F` (`U+0041`-`U+0046`) ranges, and *oct* is a Unicode codepoint in `0`-`7` (`U+0030`-`U+0037`) range.

### Float
```
┬┬<dec>┬"."┬<dec>┬───────────┬
│└──◄──┘   └──◄──┴─"e"┬─────┬┤
│                     ├<dec>┤│
│                     └──◄──┘│
└┬<hex>┬"."┬<hex>┬"p"┬─────┬─┘
 └──◄──┘   └──◄──┘   ├<hex>┤
                     └──◄──┘
```
where *dec* is a Unicode codepoint in `0`-`9` (`U+0030`-`U+0039`) range, *hex* is a Unicode codepoint in `0`-`9` (`U+0030`-`U+0039`) or `A`-`F` (`U+0041`-`U+0046`) ranges, and *oct* is a Unicode codepoint in `0`-`7` (`U+0030`-`U+0037`) range.

### String
```
─'"'┬────────────────────────┬'"'─
    ├───<non-special char>───┤
    ├"\"┬────────"n"─────────┤
    │   ├────────"r"─────────┤
    │   ├────────"t"─────────┤
    │   ├────────"\"─────────┤
    │   ├────────'"'─────────┤
    │   ├────────"$"─────────┤
    │   ├────────"'"─────────┤
    │   ├────────"0"─────────┤
    │   ├────────"a"─────────┤
    │   ├────────"b"─────────┤
    │   ├────────"f"─────────┤
    │   ├────────"v"─────────┤
    │   ├────────"?"─────────┤
    │   ├────────"e"─────────┤
    │   └───"{"┬─────┬"}"────┤
    │          ├<hex>┤       │
    │          └──◄──┘       │
    ├"$"┬────────────────────┤
    │   └"{"─<expression>─"}"┤
    └───────────◄────────────┘
```
where *non-special char* is a Unicode codepoint except the surrogate range (`U+D800`-`U+DFFF`), `"` (`U+0022`), `\` (`U+005C`), and `$` (`U+0024`), and *hex* is a Unicode codepoint in `0`-`9` (`U+0030`-`U+0039`) or `A`-`F` (`U+0041`-`U+0046`) ranges.

### Precomputed
```
─"["─<expression>─"]"─
```

### Cast
```
─"("─<expression>─")"─<expression>─
```

### Assigment
```
─<expression>─"="─<expression>─
```

### Reference
```
─"&"─<expression>─
```

### Reference Assignment
```
─<expression>─"="─"&"─
```

### Dereference
```
─"*"─<expression>─
```

### Dereference Assignment
```
─<expression>─"="─"*"─
```

### Call
```
─<expression>─<block>─
```

### Dot Syntax
```
─<expression>─"."─<expression>─
```

### Implied Dot Syntax
```
─"."─<expression>─
```

### Long Dot Syntax
```
─<expression>─"."─<expression>─<block>─
```

### Long Implied Dot Syntax
```
─"."─<expression>─<block>─
```

### Option
```
─"?"─<expression>─
```

### Option Assignment
```
─<expression>─"="─"?"─
```

### Multiplication
```
─<expression>─"*"─<expression>─
```

### Multiplication Assignment
```
─<expression>─"="─"*"─<expression>─
```

### Division
```
─<expression>─"/"─<expression>─
```

### Division Assignment
```
─<expression>─"="─"/"─<expression>─
```

### Remainder
```
─<expression>─"%"─<expression>─
```

### Remainder Assignment
```
─<expression>─"="─"%"─<expression>─
```

### Sum
```
─<expression>─"+"─<expression>─
```

### Sum Assignment
```
─<expression>─"="─"+"─<expression>─
```

### Negation
```
─"-"─<expression>─
```

### Negation Assignment
```
─"="─"-"─<expression>─
```

### Difference
```
─<expression>─"-"─<expression>─
```

### Difference Assignment
```
─<expression>─"="─"-"─<expression>─
```

### Greater
```
─<expression>─">"─<expression>─
```

### Greater Equal
```
─<expression>─">="─<expression>─
```

### Equal
```
─<expression>─"=="─<expression>─
```

### Less Equal
```
─<expression>─"<="─<expression>─
```

### Less
```
─<expression>─"<"─<expression>─
```

### Different
```
─<expression>─"!="─<expression>─
```

### Not
```
─"not"─<expression>─
```

### Not Assigment
```
─<expression>─"="─"not"─
```

### And
```
─<expression>─"and"─<expression>─
```

### And Assignment
```
─<expression>─"="─"and"─<expression>─
```

### Or
```
─<expression>─"or"─<expression>─
```

### Xor
```
─<expression>─"xor"─<expression>─
```

### Or Assignment
```
─<expression>─"="─"or"─<expression>─
```

### Block
```
─"{"┬<expression>┬────┬"}"─
    │            └";"┬┘
    └───────◄────────┘
```

### Value Declaration
```
┬"const"┬<identifier>─
└─"var"─┘
```

### If
```
┬"if"┬"("─<expression>─")"┬<block>┬──────────────┬
│    └──────<block>───────┘       └"else"┬<block>┘
└───────────────────◄────────────────────┘
```

### Loop
```
─"loop"─<block>─
```

### Break
```
─"break"┬──────┬────┬────────────┬
        ├"loop"┼"^"┬┼<expression>┘
        ├─"if"─┴─◄─┘│
        └───"out"───┘
```

### Source Unit
```
┬────────────────┬
├<expression>─";"┤
└───────◄────────┘
```

### Whitespace and Comments
A *whitespace* is a sequence of one or more Unicode codepoint with `White_Space` *binary-property*. A *comment* is either a *sigle-line comment* or a *multiple line comment*. A *single line comment* is `//`, followed by a sequence of codepoints until (but not including) the line end. A *multiple line comment* is `/*`, followed by a sequence of codepoints until, and including, the first `*/` which is not prefixed with `/`.

A combination of any number (or none) of *whitespaces* and *comments* is allowed between any two adjacent syntax constructs except inside an *identifer*, an *integer*, a *float*, and a *string* but is allowed again inside `${}`.

### Associativity
The left-associative constructs are: *dot syntax*, *long dot syntax*, *multiplication*, *division*, *remainder*, *sum*, *difference*, *and*, *or*, *xor*.

The right-associative construct are: *assignment*, *multiplication assignment*, *division assignment*, *remainder assignment*, *sum assignment*, *difference assignment*, *and assignment*, *or assignment*.

### Operator Precedence
The levels of operator precedence from the highest to the lowest:
- *long dot syntax*,
- *dot syntax*,
- *implied dot syntax*,
- *long implied dot syntax*,
- *call*,
- *reference*, *dereference*, *option*, *cast*,
- *multiplication*, *division*, *remainder*,
- *sum*, *difference*, *negation*,
- *greater*, *greater equal*, *equal*, *less equal*, *less*, *different*,
- *not*,
- *and*,
- *or*, *xor*,
- *assignment*, *reference assignment*, *dereference assignment*, *option assignment*, *mulitplication assignment*, *division assignment*, *remainder assignment*, *sum assignment*, *negation assignment*, *difference assignment*, *and assignment*, *or assignment*.

### Other Rules
*Greater*, *greater equal*, *equal*, *less equal*, *less*, *different* cannot be used as arguments one of another.

*Negation* cannot take *sum* or *difference* as its argument.
