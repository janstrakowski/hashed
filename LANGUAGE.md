# *Hashed* Programming Language Specification
## About
*Hashed* is a general-purpose compiled programming language with extremally unified WORD and metaprogramming model based on compile time code execution that can be closely integrated with the run time code.

## Compute Model
The compute model revolves around the concepts of an expression and a type. Every expression has its associated type.

A type is a custom compile-time value that represents a set of *type attributes*: objects with a string name, a reified type, and a value. Both the type and the value can be queried by a name string or by a lexographical ordinal. The operators in the language rely on specific *type attributes*: for example the call operator relies on *call{...}*.

*Identifier*:
```
┬<XID_Start>┬<XID_Continue>┬
└───"_"─────┼──────────────┤
            └──────◄───────┘
```

*XID_Start*:\
A Unicode codepoint with `XID_Start` *binary property*.

*XID_Continue*:\
A Unicode codepoint with `XID_Continue` *binary property*.

*Non-Special Char*:\
Any Unicode codepoint except the surrogate range (`U+D800`-`U+DFFF`), `"` (`U+0022`), `\` (`U+005C`), and `$` (`U+0024`).

*Hex*:\
A Unicode codepoint in `0`-`9` (`U+0030`-`U+0039`) or `A`-`F` (`U+0041`-`U+0046`) ranges.

*Dec*:\
A Unicode codepoint in `0`-`9` (`U+0030`-`U+0039`) range.

*Oct*:\
A Unicode codepoint in `0`-`7` (`U+0030`-`U+0037`) range.

*Integer*:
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

*Float*:
```
┬┬<dec>┬"."┬<dec>┬───────────┬
│└──◄──┘   └──◄──┴─"e"┬─────┬┤
│                     ├<dec>┤│
│                     └──◄──┘│
└┬<hex>┬"."┬<hex>┬"p"┬─────┬─┘
 └──◄──┘   └──◄──┘   ├<hex>┤
                     └──◄──┘
```

*String*:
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

*Precomputed*:
```
─"["─<expression>─"]"─
```
The *expression* is run at compile time, and the resulting value replaces the construct in the code.

*Cast*:
```
─"("─<expression>─")"─<expression>─
```
Marks an *expression* to be of a specific type. The type is resolved at compile time by the *exepression* in parentheses.

*Assigment*:
```
─<expression>─"="─<expression>─
```
Calls `assign(lhs, rhs)` from the lhs type. By default it sets the lhs to the value of rhs. Lhs is often a variable or a dereferenced value.

*Reference*:
```
─"&"─<expression>─
```
Calls `ref(x)` from the type of the *expression* resulting value. By default it creates a pointer to the first byte in the memory of the value resulting from the *expression*.

*Dereference*:
```
─"*"─<expression>─
```
Calls `deref(x)`

*Dereference Assigment*:
```
─"="─"*"─
```

*Option*:
```
─"?"─<expression>─
```

*Option Assignment*:
```
─"="─"?"─
```

*Procedure*:
```
─<expression>─"->"─<expression>─
```

*Procedure Assignment*:
```
─<expression>─"="─"->"─<expression>─
```

*Block*:
```
─"{"┬<expression>┬────┬"}"─
    │            └";"┬┘
    └───────◄────────┘
```

*Block Mutation*:
```
─<expression>─"="─"{"┬<expression>┬────┬"}"─
                     │            └";"┬┘
                     └───────◄────────┘
```

*Product*/*Division*/*Remainder*/*Sum*/*Difference*/*Application*/*Dot Application*/*If*/*Loop*/*Break*/*Declaration*:
```
─<expression>┬"*"┬<expression>─
             ├"/"┤
             ├"%"┤
             ├"+"┤
             ├"-"┤
```

*Product Mutation*:
```
─<expression>─"="─"*"─<expression>─
```

*Division*:
```
─<expression>─"/"─<expression>─
```

*Division Mutation*:
```
─<expression>─"="─"/"─<expression>─
```

*Remainder*:
```
─<expression>─"%"─<expression>─
```

*Remainder Assignment*:
```
─<expression>─"="─"%"─<expression>─
```

*Sum*:
```
─<expression>─"+"─<expression>─
```

*Sum Mutation*:
```
─<expression>─"="─"+"─<expression>─
```

*Difference*:
```
─<expression>─"-"─<expression>─
```

*Application*:
```
─<expression>─<block>─
```

*Dot Application*:
```
─<expression>─"."─<expression>┬───────┬
                              └<block>┘
```

*Dot Application Assignment*:
```
─<expression>─"="─"."─<expression>┬───────┬
                                  └<block>┘
```

*If*:
```
┬"if"┬"("─<expression>─")"┬<block>┬──────────────┬
│    └──────<block>───────┘       └"else"┬<block>┘
└───────────────────◄────────────────────┘
```

*Loop*:
```
─"loop"─<block>─
```

*Break*:
```
─"break"┬──────┬────┬────────────┬
        ├"loop"┼"^"┬┼<expression>┘
        ├─"if"─┴─◄─┘│
        └───"out"───┘
```

*Value Declaration*:
```
┬"const"┬<identifier>─
└─"var"─┘
```

### Source Unit
```
┬────────────────┬
├<expression>─";"┤
└───────◄────────┘
```

### Extra Information
In between any two adjacent constructs except inside integer literals (`0000`, `0xAAAA`, `0o7777`, `0b1111`), floating-point literals (`0.0`, `0.0e0`, `A.Ap`, `A.ApA`), and inside strings ("aaa") except inside string interpolation ("${1 + 2}"), there may occur any number of *whitespaces* or *comments*.

*A whitespace* is any Unicode codepoint with `White_Space` *binary property*.

*A comment* is a sequence of codepoints surrounded by a pair of `/*` (*a solidus*, `U+002F` and *an asterisk*, `U+002A`) and `*/` (*an asterisk*, `U+002A` and *a solidus*, `U+002F`) where the last character in the codepoint sequence is not `*` (*an asterisk*, `U+002A`) or prefixed with `//` (two *soliduses*, `U+002F`) and ending with the end of the line.
