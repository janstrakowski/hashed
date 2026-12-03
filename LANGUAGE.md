# *Hashed* Programming Language Specification
## Features
### Fundamental Grammatic Definitions
The next headings build upon the following definitions:
#### *identifier*
```
┬<XID_Start>┬<XID_Continue>┬
└───"_"─────┼─────"_"──────┤
            └──────◄───────┘
```
##### *XID_Start*
A Unicode codepoint with `XID_Start` *binary property*.
##### *XID_Continue*
A Unicode codepoint with `XID_Continue` *binary property*.
#### *char*
Any Unicode codepoint except the surrogate range (`U+D800`-`U+DFFF`), `"` (`U+0022`), and `\` (`U+005C`).
#### *hex*
A Unicode codepoint in `0`-`9` (`U+0030`-`U+0039`) or `A`-`F` (`U+0041`-`U+0046`) ranges.
#### *dec*
A Unicode codepoint in `0`-`9` (`U+0030`-`U+0039`) range.
#### *oct*
A Unicode codepoint in `0`-`7` (`U+0030`-`U+0037`) range.
### *File*
A *Hashed* *file* is the atomic source code unit. It doesn't have to be a literal filesystem file. The *extension* of *Hashed* files is `.hshd`. *Hashed* files are not required to be suffixed with the extension, though passing one to the compiler will result in *a warning*.

*Files* are *types*. They behave just as *blocks* without `{}` enclosing.
```
┬────────────────┬
├<expression>─";"┤
└───────◄────────┘
```
### *Module*
The compiler is given (exactly) one *module*. A *module* is either a filesystem directory or a *file* (not neccessarily filesystem).

A directory *module* is a type, every its child being its *type* *constant*. The name of the *constant* is the part of the name of the filesystem file until the first occurence of `.` (`U+002E`).
### *Type*
*Types* are sets of named *constants*. 
```
┬"{"┬───┬────────────┬──────────┬"="─<expression>┬────┬"}"┬
│   ├"."┴<identifier>┴":"─<type>┘                └";"┬┘   │
│   └───────────────────────◄────────────────────────┘    │
├──────────────────────<identifier>───────────────────────┤
├───────────────────────"&"─<type>────────────────────────┤
├───────────────────────"?"─<type>────────────────────────┤
├───────────────────<type>─"->"─<type>────────────────────┤
├───────────────────<type>─"*"─<type>─────────────────────┤
└────────────────────"!"─<expression>─────────────────────┘
```
### *expression*
```
┬─────────────────────────────────────<identifier>──────────────────────────────────────┬
├──────────────────────────────────────┬┬<dec>┬───────┬─────────────────────────────────┤
│                                      │└──◄──┘       │                                 │
│                                      └"0"┬"x"┬─────┬┤                                 │
│                                          │   ├<hex>┤│                                 │
│                                          │   └──◄──┘│                                 │
│                                          ├"o"┬─────┬┤                                 │
│                                          │   ├<oct>┤│                                 │
│                                          │   └──◄──┘│                                 │
│                                          └"b"┬─────┬┘                                 │
│                                              ├┬"0"┬┤                                  │
│                                              │└"1"┘│                                  │
│                                              └──◄──┘                                  │
├───────────────────────────────┬┬<dec>┬"."┬<dec>┬───────────┬──────────────────────────┤
│                               │└──◄──┘   └──◄──┴─"e"┬─────┬┤                          │
│                               │                     ├<dec>┤│                          │
│                               │                     └──◄──┘│                          │
│                               └┬<hex>┬"."┬<hex>┬"p"┬─────┬─┘                          │
│                                └──◄──┘   └──◄──┘   ├<hex>┤                            │
│                                                    └──◄──┘                            │
├────────────────────────────────'"'┬─────────────────────┬'"'──────────────────────────┤
│                                   ├─────<char>──────────┤                             │
│                                   ├"\"┬─────"n"─────────┤                             │
│                                   │   ├─────"r"─────────┤                             │
│                                   │   ├─────"t"─────────┤                             │
│                                   │   ├─────"\"─────────┤                             │
│                                   │   ├─────'"'─────────┤                             │
│                                   │   ├─────"$"─────────┤                             │
│                                   │   ├─────"'"─────────┤                             │
│                                   │   ├─────"0"─────────┤                             │
│                                   │   ├─────"a"─────────┤                             │
│                                   │   ├─────"b"─────────┤                             │
│                                   │   ├─────"f"─────────┤                             │
│                                   │   ├─────"v"─────────┤                             │
│                                   │   ├─────"?"─────────┤                             │
│                                   │   ├─────"e"─────────┤                             │
│                                   │   └"{"┬<hex>┬"}"────┤                             │
│                                   │       ├─────┤       │                             │
│                                   │       └──◄──┘       │                             │
│                                   ├"${"─<expression>─"}"┤                             │
│                                   └──────────◄──────────┘                             │
├──────────────────────"{"┬────────────────┬<expression>┬────┬"}"───────────────────────┤
│                         ├<identifier>─"="┘            └","┬┘                          │
│                         └────────────────◄────────────────┘                           │
├───────────────────────────────"{"┬<expression>─";"┬"}"────────────────────────────────┤
│                                  ├────────────────┤                                   │
│                                  └───────◄────────┘                                   │
├───────────────────────────────────"<<"─<type>─">>"────────────────────────────────────┤
├─────────────────────────────"("─<type>─")"─<expression>───────────────────────────────┤
├───────────────────────────"*"─<expression>┬────────────────┬──────────────────────────┤
│                                           └"="─<expression>┘                          │
├───────────────────────────────────"&"─<expression>────────────────────────────────────┤
├─────────────────────────────<expression>─"."─<expression>─────────────────────────────┤
├──────────────────<expression>─"["─<expression>─"]"┬────────────────┬──────────────────┤
│                                                   └"="─<expression>┘                  │
├─────────────────────────┬<expression>─"{"┬────────────────┬<expression>┬────┬"}"──────┤
├──────<expression>─"."───┘                ├<identifier>─"="┘            └","┬┘         │
│                                          └────────────────◄────────────────┘          │
├───────────────────────────────────"!"─<expression>────────────────────────────────────┤
├────────────────────────────────"("─<expression>─")"───────────────────────────────────┤
├┬"if"┬──"("─<expression>─")"──┬"{"┬<expression>─";"┬"}"┬───────────────────────────────┤
││    └"{"┬<expression>─";"┬"}"┘   ├────────────────┤   └"else"┬"{"┬<expression>─";"┬"}"┤
││        ├────────────────┤       └───────◄────────┘          │   ├────────────────┤   │
││        └───────◄────────┘                                   │   └───────◄────────┘   │
│└─────────────────────────────◄───────────────────────────────┘                        │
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
### Extra Information
In between any two adjacent constructs except inside integer literals (`0000`, `0xAAAA`, `0o7777`, `0b1111`), floating-point literals (`0.0`, `0.0e0`, `A.Ap`, `A.ApA`), and inside strings ("aaa") except inside string interpolation ("${1 + 2}"), there may occur any number of *whitespaces* or *comments*.

*A whitespace* is any Unicode codepoint with `White_Space` *binary property*.

*A comment* is a sequence of codepoints surrounded by a pair of `/*` (*a solidus*, `U+002F` and *an asterisk*, `U+002A`) and `*/` (*an asterisk*, `U+002A` and *a solidus*, `U+002F`) where the last character in the codepoint sequence is not `*` (*an asterisk*, `U+002A`) or prefixed with `//` (two *soliduses*, `U+002F`) and ending with the end of the line.