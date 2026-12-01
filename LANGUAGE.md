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