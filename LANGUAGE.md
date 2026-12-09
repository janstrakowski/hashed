# *Hashed* Programming Language Specification
## About
*Hashed* is a general-purpose compiled programming language with unified type model and metaprogramming model based on compile time code execution that can be closely integrated with the run time code.

## Syntax
### Whitespaces and Comments
#### Whitespace
A ***whitespace*** is a sequence of one or more Unicode codepoints with `White_Space` *binary-property*. The token is right-associative, meaning once the first codepoint matches this rule, the token embraces all the codepoints until the first one that does not match.
#### Comment
```
┬──<non-line-break>┬───┬
├─────────◄────────┘   │
└"/*"┬────────────┬"*/"┘
     ├<codepoint>─┤
     ├"\"┐        │
     └─◄─┴───◄────┘
```
where
- *non-line-break* is any Unicode codepoint except the surrogate range (`U+D800`-`U+DFFF`), *line-feed* (`U+000A`), *carriage-return* (`U+000D`), *next-line* (`U+0085`), *vertical-tab* (`U+000B`), *form-feed* (`U+000C`), *line-separator* (`U+2028`), and *paragraph-separator* (`U+2029`),
- *codepoint* is any Unicode codepoint except the surrogate range (`U+D800`-`U+DFFF`), and `/` (`U+005C`).
#### Convention
Unless said otherwise, a combination of any number of *whitespaces* and *comments* can occur between any two adjacents grammar constructs. For example `1+2` and `1 + 2` are both valid.
### Identifier
```
┬<XID_Start>┬<XID_Continue>┬
└───"_"─────┼──────────────┤
            └──────◄───────┘
```
where 
- *XID_Start* is a Unicode codepoint with `XID_Start` *binary property*,
- *XID_Continue* is a Unicode codepoint with `XID_Continue` *binary property*.

*Whitespaces* and *comments* are not present in *identifiers*.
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
where 
- *dec* is a Unicode codepoint in `0`-`9` (`U+0030`-`U+0039`) range,
- *hex* is a Unicode codepoint in `0`-`9` (`U+0030`-`U+0039`) or `A`-`F` (`U+0041`-`U+0046`) ranges,
- *oct* is a Unicode codepoint in `0`-`7` (`U+0030`-`U+0037`) range.

*Whitespaces* and *comments* are not present in *integers*.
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
where 
- *dec* is a Unicode codepoint in `0`-`9` (`U+0030`-`U+0039`) range,
- *hex* is a Unicode codepoint in `0`-`9` (`U+0030`-`U+0039`) or `A`-`F` (`U+0041`-`U+0046`) ranges,
- *oct* is a Unicode codepoint in `0`-`7` (`U+0030`-`U+0037`) range.

*Whitespaces* and *comments* are not present in *floats*.

*Floats* take precedence before *dot syntaxes* with *integers*, otherwise `1.2` for example, would be intepreted as *dot syntax* with integers `1` and `2`.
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
where 
- *non-special char* is any Unicode codepoint except the surrogate range (`U+D800`-`U+DFFF`), `"` (`U+0022`), `\` (`U+005C`), and `$` (`U+0024`),
- *hex* is a Unicode codepoint in `0`-`9` (`U+0030`-`U+0039`) or `A`-`F` (`U+0041`-`U+0046`) ranges.

*Whitespaces* and *comments* are not present inside *strings* except they may be present as the part of the *expression* inside `${}` (string interpolation).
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
─<expression>─"&="─
```

### Dereference
```
─"*"─<expression>─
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
─<expression>─"?="─
```

### Multiplication
```
─<expression>─"*"─<expression>─
```

### Multiplication Assignment
```
─<expression>─"*="─<expression>─
```

### Division
```
─<expression>─"/"─<expression>─
```

### Division Assignment
```
─<expression>─"/="─<expression>─
```

### Remainder
```
─<expression>─"%"─<expression>─
```

### Remainder Assignment
```
─<expression>─"%="─<expression>─
```

### Sum
```
─<expression>─"+"─<expression>─
```

### Sum Assignment
```
─<expression>─"+="─<expression>─
```

### Negation
```
─"-"─<expression>─
```

### Difference
```
─<expression>─"-"─<expression>─
```

### Difference Assignment
```
─<expression>─"-="─<expression>─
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
─<expression>─"not="─
```

### And
```
─<expression>─"and"─<expression>─
```

### And Assignment
```
─<expression>─"and="─<expression>─
```

### Or
```
─<expression>─"or"─<expression>─
```
### Or Assignment
```
─<expression>─"or="─<expression>─
```

### Xor
```
─<expression>─"xor"─<expression>─
```

### Xor Assignment
```
─<expression>─"xor="─<expression>─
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
- *assignment*, *reference assignment*, *option assignment*, *mulitplication assignment*, *division assignment*, *remainder assignment*, *sum assignment*, *difference assignment*, *not assigment*, *and assignment*, *or assignment*.

### Other Rules
*Greater*, *greater equal*, *equal*, *less equal*, *less*, *different* cannot be used as arguments one of another.

*Negation* cannot take *sum* or *difference* as its argument.
