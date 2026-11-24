# *Hashed* Programming Language Specification
## Grammar
```ebnf
file := { file object };
file object := value declaration;
value declaration := variability specifier, name specifier, ':', type specifier, [ "=", initializer ];
variability specifier := "var" | "const";
name specifier := identifier;
identifier := ( ? Unicode XID_Start ? | "_" ), { ? Unicode XID_Continue ? | "_" };
type specifier := type name reference | sum type specifier | product type specifier | generated memory type specifier;
type name reference := identifier;
sum type specifier := type specifier { "+", type specifier }, [ "+" ];
product type specifier := type specifier { "*", type specifier }, [ "*" ];
generated memory type specifier := "genmem", type specifier;
initializer := expression;
expression := value name reference | procedure call | procedure definition | expression sequence | product type construction | type disambiguation | status to logical conversion | failure emission | control flow branching expression | logical operation | arithmetic operation;
```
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
### *Floats*
*A float* represents a floating-point number characterised by a radix (base), a signed exponent and a signless mantissa. The value of *a float* is the mantissa multiplied by the radix to the power of the exponent. Although mantisas are positive, negative *floats* can be archieved with the *arthimetic negation operator* and by performing other operations.
#### *Decimal Floats*
*A decimal float* is *a float* of radix 10, noted using `0123456789` digits (ASCII only). A *decimal float* starts with a sequnce of one or more `0123456789`, followed by `.` character, followed by another sequence of one or more `0123456789` character. `.` character in-between the two decimal digit sequnces is what differantiates between *a float* and an decimal *integer* (*an integer* takes form of `0123`, whereas *a float* `01.23`). After that, *a float* may be suffixed by a construct to specify the exponent: `exp` prefix keyword, optionally followed by `-` character, if the exponent is negative, followed by a sequence of one or more `0123456789` characters. Whitespace is allowed nowhere in *floats*, except surrounding `exp` keyword (e.g. `012 exp -34` is legal but `012 exp - 34` is not).
#### *Binary Floats*
*A binary float* is *a float* of radix 2, noted with hexadecimal numbers using `0123456789` digits and `aAbBcCdDeEfF` letters. *A binary float* starts with `binary` keyword, followed by a sequnce of one or more `0`-`9`, `aBcCdDeEfF` characters, followed by `.` character, followed by a sequence of one or more `0`-`9`, `aAbBcCdDeEfF` characters. `.` character is essential to distuingish between *a hexadecimal float* and a binary *integer* (`binary 11.00` is *a float*; `binary 11` is *an integer*). All said elements may be followed by an optional exponent part: `exp` prefix keyword, an optional `-` character if the exponent is negative, a sequence of one or more `0`-`9`, `aAbBcCdDeEfF` characters. Whitespace is allowed nowhere, except surrounding the keywords (`binary`, `exp`).
### *Strings*
*A string* is a sequence of characters, usually Unicode. *A string* consist of a sequence of zero or more *specifiers*, followed by *the content* wrapped in *the quotes*.

The *specifiers*, in terms of *strings*, are keywords that indicate the string has specific properties (e.g. encoding). If *a specifier* occurs multiple times, it is treated as if only one such *specifier* occured.
#### Encodings
In *Hashed*, strings can be encoded with UTF-8, UTF-16 or UTF-32. If the string should be encoded with UTF-16 or UTF-32 either `utf16` or `utf32` specifier must be present. If none of theese *specifiers* are present, UTF-8 encoding is assumed.
