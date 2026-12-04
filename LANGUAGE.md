# *Hashed* Programming Language Specification
## Syntax
### *Identifier*
```
┬<XID_Start>┬<XID_Continue>┬
└───"_"─────┼──────────────┤
            └──────◄───────┘
```

A *constant name*, a *value reference* and a *field name* are *identifiers*.
#### *XID_Start*
A Unicode codepoint with `XID_Start` *binary property*.
#### *XID_Continue*
A Unicode codepoint with `XID_Continue` *binary property*.
### *Non-Special Char*
Any Unicode codepoint except the surrogate range (`U+D800`-`U+DFFF`), `"` (`U+0022`), `\` (`U+005C`), and `$` (`U+0024`).
### *Hex*
A Unicode codepoint in `0`-`9` (`U+0030`-`U+0039`) or `A`-`F` (`U+0041`-`U+0046`) ranges.
### *Dec*
A Unicode codepoint in `0`-`9` (`U+0030`-`U+0039`) range.
### *Oct*
A Unicode codepoint in `0`-`7` (`U+0030`-`U+0037`) range.
### *Type Constructor*
```
─"{"┬───┬───────────────┬──────────┬"="─<expression>┬────┬"}"─
    ├"."┴<constant name>┴":"─<type>┘                └";"┬┘
    └──────────────────────────◄────────────────────────┘
```
### *Reference Type*
```
─"&"─<type>─
```
### *Optional Type*
```
─"?"─<type>─
```
### *Procedure Type*
```
─<type>─"->"─<type>─
```
### *Product Type*
```
─<type>─"*"─<type>─
```
### *Substituted Type*
```
─"!"─<expression>─
```
### *Type*
```
┬<value reference>─┬
├──<pointer type>──┤
├─<optional type>──┤
├─<procedure type>─┤
└<substituted type>┘
```
### *Integer*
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
### *Float*
```
┬┬<dec>┬"."┬<dec>┬───────────┬
│└──◄──┘   └──◄──┴─"e"┬─────┬┤
│                     ├<dec>┤│
│                     └──◄──┘│
└┬<hex>┬"."┬<hex>┬"p"┬─────┬─┘
 └──◄──┘   └──◄──┘   ├<hex>┤
                     └──◄──┘
```
### *String*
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
### *Named Set*
```
─"{"┬────────────────┬<expression>┬────┬"}"─
    ├<field name>─"="┘            └","┬┘
    └────────────────◄────────────────┘
```
### *Block*
```
─"{"┬<expression>─";"┬"}"─
    ├────────────────┤
    └───────◄────────┘
```
### *Type-As-Value*
```
─"<<"─<type>─">>"─
```
### *Cast*
```
─"("─<type>─")"─<expression>─
```
### *Dereference*
```
─"*"─<expression>─
```
### *Dereferential Assigment*
```
─"*"─<expression>─"="─<expression>─
```
### *Reference*
```
─"&"─<expression>─
```
### *Call*
```
─<expression>─<named set>─
```
### *Dot Call*
```
─<expression>─"."─<expression>─<named set>─
```
### *Dot Access*
```
─<expression>─"."─<expression>─
```
### *Keyed Access*
```
─<expression>─"["─<expression>─"]"
```
### *Keyed Assigment*
```
─<expression>─"["─<expression>─"]"─"="─<expression>─
```
### *Value Assigment*
```
─<value reference>─"="─<expression>─
```
### *If*
```
┬"if"┬"("─<expression>─")"┬<block>┬──────────────┬
│    └──────<block>───────┘       └"else"┬<block>┘
└───────────────────◄────────────────────┘
```
### *expression*
```
┬─────────────────────────────────────<identifier>──────────────────────────────────────┬
├───────────────────────────────────"!"─<expression>────────────────────────────────────┤
├────────────────────────────────"("─<expression>─")"───────────────────────────────────┤
├────────────────────────────"loop"─"{"┬<expression>─";"┬"}"────────────────────────────┤
│                                      ├────────────────┤                               │
│                                      └───────◄────────┘                               │
├───────────────────────────"break"┬──────┬────┬────────────┬───────────────────────────┤
│                                  ├"loop"┼"^"┬┼<expression>┘                           │
│                                  ├─"if"─┴─◄─┘│                                        │
│                                  └───"out"───┘                                        │
├───────────────────┬"const"┬<identifier>┬──────────┬────────────────┬──────────────────┤
│                   └─"var"─┘            └":"─<type>┴"="─<expression>┘                  │
├──────────────────────────"build"─"{"┬────────────────┬"}"─────────────────────────────┤
│                                     ├<expression>─";"┤                                │
│                                     └───────◄────────┘                                │
├─────────────────────────────<expression>─"*"─<expression>─────────────────────────────┤
├─────────────────────────────<expression>─"/"─<expression>─────────────────────────────┤
├─────────────────────────────<expression>─"%"─<expression>─────────────────────────────┤
├─────────────────────────────<expression>─"+"─<expression>─────────────────────────────┤
├─────────────────────────────<expression>─"-"─<expression>─────────────────────────────┤
├───────────────────────────────────"-"─<expression>────────────────────────────────────┤
├─────────────────────────────<expression>─">"─<expression>─────────────────────────────┤
├────────────────────────────<expression>─">="─<expression>─────────────────────────────┤
├────────────────────────────<expression>─"=="─<expression>─────────────────────────────┤
├────────────────────────────<expression>─"<="─<expression>─────────────────────────────┤
├─────────────────────────────<expression>─"<"─<expression>─────────────────────────────┤
├────────────────────────────<expression>─"!="─<expression>─────────────────────────────┤
├────────────────────────────<expression>─"and"─<expression>────────────────────────────┤
├────────────────────────────<expression>─"or"─<expression>─────────────────────────────┤
└──────────────────────────────────"not"─<expression>───────────────────────────────────┘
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
