# *Hashed*: Informal Specification
## Grammar
### Case-Insensitivity
Identifiers and keywords are **case-insensitive**. Two identifiers or keywords `X` and `Y` are equivalent (equal) if and only if `toNFKC_Casefold(NFD(X))` is equal to `toNFKC_Casefold(NFD(Y))`.
### Comments
Comments start with `#`, and end with the end of the line or with an unescaped `#`. `#` is escaped with `\#`.
### Identifiers
An identifier starts with a Unicode character with the XID_Start binary property, followed by zero or more characters with the XID_Continue property. All characters must either belong to the same script or be one of the following mixes of scripts:
 - *Latin*, *Han*, *Hiragana*, *Katakana*;
 - *Latin*, *Han*, *Bopomofo*;
 - *Latin*, *Han*, *Hangul*.
### Integers
There are 4 supported notations for an integer:
  #### *Binary Notation*
  `binary` or `bin` keyword, followed by `[01]+`.
  ```
  binary 01110
  bin 01110
  ```
  #### *Octal Notation*
  `octal` or `oct` keyword, followed by `[0-7]+`.
  ```
  octal 655
  oct 655
  ```
  #### *Decimal Notation*
  `[0-9]+`.
  ```
  1234
  ```
  #### *Hexadecimal Notation*
  `hexadecimal` or `hex` keyword, followed by `[a-fA-F0-9]+`.
  ```
  hexadecimal 1FF
  hex 1FF
  ```
### Floating-Point Numbers
A floating-point number (a.k.a. *a float*) can be expressed in two variants: a base-10 floating point number or a base-2 floating point number, noted with **hexadecimal digits**.
#### Base-10
A *base-10 floating-point number* starts with `[0-9]+\.[0-9]+` (no space is allowed in between), and can be optionally followed by `exp` keyword, followed by *an exponent* `[-]?[0-9]+`. Numbers with an *exponent* are meant to be interpreted as the fraction part (`[0-9]+\.[0-9]+`) multiplied by 10 to the power of the exponent.
```
14.5
2.99792458E8
2.99792458e8
```
