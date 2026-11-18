# *Hashed* Programming Language Specification
## Grammar
### Case-Insensitivity
The language is **case-insensitive**, or more precisely, *identifiers* and *keywords* are.

A comparison of *keywords* and *identifiers* should produce effectively the same result as applying to them (the Unicode operation) `toNFKC_Casefold`, and then comparing the resulting values verbatim.
### *Whitespace*
*Whitespace* is a sequence of one or more Unicode characters with `White_Space` (Unicode) property.

Unless said otherwise, *whitespace* can reside between any two adjacent grammar constructs (e.g. `1+2` is as much correct as `1 + 2`). *Keywords* and *identifiers* are supposed to contain no *whitespace*. E.g. while `abc` may be an *identifier* or a *keyword*, `ab c` may not.
### *Identifiers*
*Identifiers* consist of a leading Unicode character that has the `IDX_Start` *binary-property*, followed by zero or more Unicode characters with `IDX_Continue` *binary-property*.

Due to possible attacks exploiting two distinct Unicode codepoints looking similar or the same (e.g. 'a' and 'а'), *identifiers* must comply with the following rules. *Identifiers* must either have all their characters belong to the same (Unicode) *script* or consist of one of the following combinations of *scripts*:
 - Latin + Han + Hiragana + Katakana
 - Latin + Han + Bopomofo
 - Latin + Han + Hangul

### *Integers*
#### Decimal *Integers*
*Integers* can be expressed as base-10 numbers using classic `0123456789` digits. The integer is simply a sequence of one or more decimal (ASCII) digits. No *whitespace* is allowed in such a sequence.
##### Examples
```
0
10
999
```
#### Binary *Integers*
*Integers* can also be expressed as base-2 numbers with `01` (ASCII) digits. Then the *integer* starts with a `binary` prefix keyword, followed by a sequence of one or more `0` or `1` characters. No *whitespace* is allowed in the sequence.
##### Examples
```
binary 0
binary 1
binary 110011
```
#### Octal *Integers*
*Integers* can be expressed as base-8 numbers with `01234567` (ASCII) digits. An octal *integer* starts with an `octal` prefix keyword, followed by a sequence of one or more `0`-`7` (ASCII) digits. No *whitespace* is allowed in the sequence.
##### Examples
```
octal 0
octal 7
octal 17
```
#### Hexadecimal *Integers*
*Integers* can be expressed as base-16 numbers with `0123456789` digits and the letters `abcdef` or `ABCDEF` (`a`=10,`b`=11,`c`=12,`d`=13,`e`=14,`f`=15). A hexadecimal *integer* starts with a `hexadecimal` or `hx` prefix keyword, followed by a sequence of one or more `0`-`9`, `aAbBcCdDeEfF` characters. No *whitespace* is allowed in the sequence.
##### Examples
```
hexadecimal 0
hx 1
hx 1f
hexadecimal 1F
```
