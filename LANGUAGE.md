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
┬<XID_Start>┬<XID_Continue>┬
└───"_"─────┼─────"_"──────┤
            └──────◄───────┘
```
### *type*
```
┬"{"┬───┬────────────┬──────────┬"="─<expression>┬────┬"}"┬
│   ├"."┴<identifier>┴":"─<type>┘                └";"┬┘   │
│   └───────────────────────◄────────────────────────┘    │
├──────────────────────<identifier>───────────────────────┤
├───────────────────────"&"─<type>────────────────────────┤
├───────────────────────"?"─<type>────────────────────────┤
├───────────────────<type>─"->"─<type>────────────────────┤
└───────────────────<type>─"*"─<type>─────────────────────┘
```
### *expression*
```
┬───────────────<identifier>───────────────┬
├"{"┬────────────────┬<expression>┬────┬"}"┤
│   ├<identifier>─"="┘            └","┬┘   │
│   └────────────────◄────────────────┘    │
├─────────"{"┬<expression>─";"┬"}"─────────┤
│            └───────◄────────┘            │
```
#### *XID_Start*
A Unicode codepoint with `XID_Start` *binary property*.
#### *XID_Continue*
A Unicode codepoint with `XID_Continue` *binary property*.