# *Hashed* Programming Language Specification
## Grammar
```
┬<value declaration>┬
├───────────────────┤
└────────◄──────────┘
```
### *value declaration*
```
┬"const"┬<identifier>┬──────────┬────────────────┬";"─
└─"var"─┘            └":"─<type>┴"="─<expression>┘
```
### *identifier*
```
┬<ID_Start>┬<ID_Continue>┬
└───"_"────┼─────"_"─────┤
           └──────◄──────┘
```
#### *ID_Start*
A Unicode codepoint with `XID_Start` *binary property*.
#### *ID_Continue*
A Unicode codepoint with `XID_Continue` *binary property*.