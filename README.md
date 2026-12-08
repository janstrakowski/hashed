**Work in progress**

This project is in its early development.

I'm writing the language specification, and after it's done, I'm going to start the implementation.

---

# Hashed
*Hashed* is a compiled statically typed systems programming language with simplicity and power in mind, that has a well-integrated compile-time-code-execution based metaprogramming framework.

In *Hashed* types are sets of named constants. The compiler and the compile-time code access them to determine what is applicable to the type. For example (I haven't started settling the memory model yet, so it's just a hypotetical example) when the compiler wonders how to allocate a variable of type A on the stack, it could query type A's `size` property and allocate `size` bytes.

*Hashed* supports metaprogramming with compile-time-execution. Use `!<expression>` to run code at compile-time, and *paste* the result in the place of `!<expression>`. For example (this design is also not settled), make an *Int* list type with `!list{Int}`.
## Examples
(The examples will show up once the specification is finished.)
## Specification
It's not finished yet; but you can see it here [LANGUAGE.md](LANGUAGE.md).
## License
[MIT](LICENSE.txt).
## Note About Name
The name *Hashed* may not be final. If a better name is found or proposed, it will probably replace the original.
## Donate
See [DONATIONS.md](DONATIONS.md).
