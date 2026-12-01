# *Hashed* Programming Language Specification
## Grammar
> ```
> ═══
> ```
> means
> ```
> ─┬──────────────┬─
>  └─<whitespace>─┘
> ```
```
START─┬─<value declaration>─┬─END
```
### *Value Declaration*
```
START─┬─"const"─┬─<identifier>─┬─────────────┬─"="──<expression>──";"──END
      └──"var"──┘              └─":"──<type>─┘
```

